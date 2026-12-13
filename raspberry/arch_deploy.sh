#!/bin/bash

############################################################################################################################
###															####
###	Arch Linux Deploy Script for Raspberry Pi 4 / 4B / 5								####
###	Author: Máté Gál												####
###	Contact: gal.mateo@protonmail.com										####
###															####
###	Usage Sample:													####
###	sudo bash arch_deploy.sh sdc											####
###															####
############################################################################################################################
														
BAR_WIDTH=85

check_packages() 
{
	# Check Prerequisites
	print_color "Checking prerequisites:" "green"
	package_list=(
	# Package Name	# Necessary Commands
	"base-devel"	# awk, xargs, mkdir, echo, clear, lsblk, swapoff, kill, umount, wipefs, blockdev, mount, grep
	"lsof"		# lsof
	"gptfdisk"	# sgdisk
	"parted"	# parted
	"dosfstools"	# mkfs.vfat
	"e2fsprogs"	# mkfs.ext4	
	"pv"		# pv ( progress bar )
	"uboot-tools"	# mkscr
	)
	non_installed_packages=()
	all_installed=true

	# Iterating over the prerequisites ( list of packages )
	# And checking one-by-one if they are installed
	for package in "${package_list[@]}"; do
		if ! pacman -Q "$package" &> /dev/null; then
			non_installed_packages+=("$package")
			all_installed=false # A package is missing, so set the flag to false
		fi
	done
	# Evaluation / Installation
	if "$all_installed"; then
		print_color "All prerequisites satisfied. Nothing to do here." "blue"
	else
		print_color "⚠️ The following packages are NOT installed: ${non_installed_packages[*]}" "yellow"
		
		# Installing necessary packages
		for package in "${non_installed_packages[@]}"; do
			print_color "Installing $package..." "blue"
			sudo pacman -S --noconfirm "$package" > /dev/null
		done
	fi
	
	# Check if packages had been successfully installed
	for package in "${package_list[@]}"; do
		if ! pacman -Q "$package" &> /dev/null; then
			print_color "Could not install one or more packages!" "red"
			exit 1
		fi
	done
}

############################################################################################################################

check_device_exist()
{
	print_color "\nPreparing device: $DEVICE" "green"
	# Check if device exists
	if [[ ! -b "$DEVICE" ]]; then	
		print_color "Error: Device $DEVICE does not exist" "red"
		print_color "Available devices: " "yellow"
		ALL_DEVICES=$(lsblk -o NAME,SIZE -n -d | awk '{print $1 " ( " $2 " )"}')
		echo "$ALL_DEVICES" | while IFS= read -r line; do
			print_color "$line" "yellow"
		done
		print_color "Usage Sample: sudo $0 sda\n" "blue"
		exit 1
	fi
}

swap_off()
{
	print_color "Turning Swap Off..." "blue"
	sudo swapoff ${DEVICE}* 2>/dev/null
	# Check if swap is actually turned off on device
	if [ -n "$(swapon --show | grep $DEVICE)" ]; then
		print_color "Could not turn off swap on $DEVICE" "red"
		exit 1
	fi
}

kill_processes()
{
	print_color "Killing processes..." "blue"
	local max_attempts=3

	for ((attempt=1; attempt<=max_attempts; attempt++)); do
		sudo lsof -- ${DEVICE}* 2>/dev/null | awk 'NR>1 {print $2}' | xargs -r sudo kill -9 >/dev/null 2>&1
		sleep 1 # Wait a sec to let processes die

		LSOF_OUTPUT=$(sudo lsof -- ${DEVICE}* 2>/dev/null | awk 'NR>1')
		if [ -z "$LSOF_OUTPUT" ]; then
			return 0
		fi

		if [ "$attempt" -lt "$max_attempts" ]; then
			print_color "Processes still active on $DEVICE (attempt $attempt/$max_attempts), retrying..." "yellow"
		fi
	done

	print_color "Error: Could not kill all processes using $DEVICE after $max_attempts attempts" "red"
	exit 1
}

unmount_partitions()
{
	print_color "Unmounting partitions..." "blue"
	sync
	partitions=$(lsblk -ln -o NAME $DEVICE | grep -v "^$(basename $DEVICE)$" | awk '{print "/dev/"$1}')
	for partition in $partitions; do
		sudo umount "$partition" > /dev/null 2>&1 || sudo umount -l "$partition" > /dev/null 2>&1
	done
	sync
	# Check if they are actually unmounted
	mount_points=$(lsblk -n -o MOUNTPOINT $DEVICE | grep -v "^$")
	if [ "$mount_points" ]; then
		print_color "Could not unmount all partitions on: $DEVICE!" "red"
		exit 1
	fi
}

wipe_device()
{
	print_color "Wiping Partition Signatures..." "blue"
	print_color "Deleting Partition Table..." "blue"
	if command -v sgdisk &> /dev/null; then
		sudo sgdisk --zap-all ${DEVICE} > /dev/null 2>&1
	else
		sudo wipefs --all --force ${DEVICE} > /dev/null 2>&1
	fi	
	print_color "Force-Reload Partition Table..." "blue"
	sudo blockdev --rereadpt ${DEVICE}
}

partitioning()
{
	print_color "Create MS-DOS MBR..." "blue"
	sudo parted -s ${DEVICE} mklabel msdos > /dev/null 2>&1
	print_color "Partitioning..." "blue"
	sudo parted -s ${DEVICE} mkpart primary fat32 1MiB 513MiB > /dev/null 2>&1
	sudo parted -s ${DEVICE} mkpart primary ext4 513MiB 100% > /dev/null 2>&1
}

format_partitions()
{
	print_color "Formatting Partitions..." "blue"
	sudo mkfs.vfat -F32 "${PART_PREFIX}1" > /dev/null 2>&1
	sudo mkfs.ext4 -F "${PART_PREFIX}2" > /dev/null 2>&1
}

mount_partitions()
{
	print_color "Creating Mount Points..." "blue"
	root=/mnt/root
	boot=/mnt/boot
	for path in $boot $root; do
		sudo mkdir -p "$path"
	done
	print_color "Mounting Partitions..." "blue"
	sudo mount -t vfat "${PART_PREFIX}1" $boot
	sudo mount "${PART_PREFIX}2" $root
}

prep_device()
{
	check_device_exist $DEVICE
	swap_off $DEVICE
	kill_processes $DEVICE
	unmount_partitions $DEVICE
	wipe_device $DEVICE
	partitioning $DEVICE
	format_partitions $DEVICE
	mount_partitions $DEVICE
}

############################################################################################################################

download_image()
{
	local url='http://os.archlinuxarm.org/os/ArchLinuxARM-rpi-aarch64-latest.tar.gz'
	local filename=$(basename "$url")

	if [ -f "$filename" ]; then
		print_color "File already exists. Skipping download." "blue"
	else
		print_color "Downloading Image File..." "blue"
		if ! COLUMNS=$BAR_WIDTH wget -q --show-progress --progress=bar:force -O "$filename" "$url"; then
			print_color "Error: Download failed. Deleting incomplete file..." "red"
			rm -f "$filename"
		fi
	fi
}

extract_image()
{
	print_color "Extracting Image..." "blue"
	local root_partition="/mnt/root"
	local boot_partition="/mnt/boot"
	sudo bash -c "pv -w $BAR_WIDTH ArchLinuxARM-rpi-aarch64-latest.tar.gz | bsdtar -xzf - -C $root_partition"
	print_color "Syncing content..." "blue"
	sync
	print_color "Copying boot Partition..." "blue"
	sudo mv $root_partition/boot/* $boot_partition
}

patch_boot()
{
	print_color "Patching the Boot Config Files..." "blue"
	local boot_partition="/mnt/boot"
	(
		cd "$boot_partition" || exit 1
		sed -i 's/booti ${kernel_addr_r} ${ramdisk_addr_r}:${filesize} ${fdt_addr_r};/booti ${kernel_addr_r} ${ramdisk_addr_r}:${filesize} ${fdt_addr};/' boot.txt
		sed -i 's/booti ${kernel_addr_r} - ${fdt_addr_r};/booti ${kernel_addr_r} - ${fdt_addr};/' boot.txt
		./mkscr > /dev/null
	)
}

post_install_script()
{
# Note: systemctl enable --now does not work.
# Use systemctl enable instead.

print_color "Deploying Post Install Script..." "blue"
local root_partition='/mnt/root'

# Heredoc which contains the post install script
cat << 'EOF' > $root_partition/root/post_install.sh
#!/bin/bash

# Setting Keyboard to Hungarian
loadkeys hu

# Starting Wifi TUI
wifi-menu

# Generating Keys for Pacmanf
pacman-key --init
pacman-key --populate archlinuxarm

# Updating System
pacman -Syyu --noconfirm

# Configuring Sudoers Group
pacman -S --noconfirm sudo
usermod -aG wheel alarm
echo "%wheel ALL=(ALL:ALL) ALL" | tee -a /etc/sudoers

# Setting up SSH Connectioná
pacman -S --noconfirm openssh
systemctl enable sshd

# Setting Timezone / Timesync / Keymap / Hostname
localectl set-locale LANG=en_US.UTF-8
localectl set-keymap hu
locale-gen
timedatectl set-timezone Europe/Zurich
pacman -S --noconfirm ntp
systemctl enable ntpd.service
timedatectl set-ntp true
hostnamectl set-hostname alarm

# Remove conflicting mainline kernel & U-Boot packages individually (no prompts)
for pkg in linux-aarch64 linux-aarch64-headers uboot-raspberrypi; do
    if pacman -Q "$pkg" &>/dev/null; then
        pacman -Rdd --noconfirm "$pkg"
    fi
done

# Deploy Raspberry Pi kernel & bootloader cleanly
yes | pacman -S --noconfirm --overwrite '/boot/*' linux-rpi linux-rpi-headers raspberrypi-bootloader
rm -f /boot/*.pacsave
usermod -aG video,render alarm

# Extending the Video Memory 
sed -i 's/^dtoverlay=vc4-kms-v3d$/dtoverlay=vc4-kms-v3d,cma-512/' /boot/config.txt

# Deploy Display Manager & Minimal XFCE Desktop
pacman -S --noconfirm ly xfce4 xorg-server xorg-xinit pipewire wireplumber mesa vulkan-broadcom vulkan-mesa-layers

# Optional: Disable xfwm4 compositing for the 'alarm' user (works cleanly without X11/D-Bus)
mkdir -p /home/alarm/.config/xfce4/xfconf/xfce-perchannel-xml
cat << 'XFCE_EOF' > /home/alarm/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="use_compositing" type="bool" value="false"/>
  </property>
</channel>
XFCE_EOF
chown -R alarm:alarm /home/alarm/.config

systemctl enable ly@tty2.service
systemctl disable getty@tty2.service

# Deploy Network Manager Applet for XFCE
sudo pacman -S --noconfirm networkmanager network-manager-applet

# Disable netctl and enable Network Manager
sudo systemctl stop netctl@*.service 2>/dev/null || true
sudo systemctl disable netctl@*.service 2>/dev/null || true
sudo systemctl enable NetworkManager.service

reboot

EOF
	
	chmod +x $root_partition/root/post_install.sh
}

deploy_arch()
{
	print_color "\nDeploying Arch Linux ARM:" "green"
	download_image
	extract_image
	patch_boot
	post_install_script
	unmount_partitions $DEVICE
}
############################################################################################################################

print_color()
{
	# Pretty print with colors in the Terminal
	local text="$1"
	local color_name="$2"
	local color_code=""

	# Define ANSI color codes
	case "$color_name" in
		"black")   color_code="\033[0;30m" ;;
		"red")     color_code="\033[0;31m" ;;
		"green")   color_code="\033[0;32m" ;;
		"yellow")  color_code="\033[0;33m" ;;
		"blue")    color_code="\033[0;34m" ;;
		*)
		echo "Warning: Unsupported color '$color_name'. Using default (no color)." >&2
		color_code=""
		;;
	esac

	if [[ -n "$color_code" ]]; then
		echo -e "${color_code}${text}\033[0m"
	else
		echo "$text"
	fi
}

print_title()
{
	print_color "#####################################################################################" "green"
	print_color "##  Welcome to the Arch Linux Deploy Script for Raspberry Pi 4 / 4B / 5!\t###" "green"
	print_color "##  Usage Sample: sudo bash $0 sda\t\t\t\t\t###" "green"	
	print_color "##  Author: Máté Gál\t\tContact: gal.mateo@protonmail.com\t\t###" "green"
	print_color "#####################################################################################\n" "green"
}

############################################################################################################################

main()
{
	if [[ "$EUID" -ne 0 ]]; then
		print_color "Error: Please run this script with sudo." "red"
		exit 1
	fi

	if [[ -z "$1" ]]; then
		print_color "Error: No target device specified." "red"
		print_color "Usage Sample: sudo bash $0 sdc" "blue"
		exit 1
	fi

	DEVICE="/dev/${1#/dev/}"

	if [[ "$DEVICE" =~ (mmcblk|nvme)[0-9]+$ ]]; then
		PART_PREFIX="${DEVICE}p"
	else
		PART_PREFIX="${DEVICE}"
	fi

	clear
	print_title
	check_packages
	prep_device "$DEVICE"
	deploy_arch "$DEVICE"
	print_color "\nDone. \n(1) Remove media!\n(2) Insert media to RPi!\n(3) Login user: root / pass: root\n(4) Execute: bash post_install.sh" "green"
}

main "$1"
