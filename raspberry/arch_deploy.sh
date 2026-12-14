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
			exit 1
		fi
	fi
}

extract_image()
{
	print_color "Extracting Image..." "blue"
	local root_partition="/mnt/root"
	local boot_partition="/mnt/boot"
	local width="${BAR_WIDTH:-85}"

	sudo bash -c "set -o pipefail; pv -w $width ArchLinuxARM-rpi-aarch64-latest.tar.gz | bsdtar -xzf - -C $root_partition" || {
		print_color "Error: Failed to extract image!" "red"
		exit 1
	}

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

# Starting Wifi TUI and verifying network connectivity
if ! wifi-menu; then
    echo "Error: Wi-Fi setup failed or was canceled. Aborting post-install."
    exit 1
fi

echo "Verifying internet connection..."
if ! ping -c 2 -W 5 archlinuxarm.org &>/dev/null; then
    echo "Error: No internet connection detected after Wi-Fi setup. Aborting post-install."
    exit 1
fi

# Generating Keys for Pacman
pacman-key --init
pacman-key --populate archlinuxarm

# Updating System
pacman -Syyu --noconfirm

# Configuring Sudoers Group
pacman -S --noconfirm sudo
usermod -aG wheel alarm
echo "%wheel ALL=(ALL:ALL) ALL" | tee -a /etc/sudoers

# Setting up SSH Connection
pacman -S --noconfirm openssh
systemctl enable sshd

# Setting Timezone / Timesync / Keymap / Hostname
echo "LANG=en_US.UTF-8" > /etc/locale.conf
echo "KEYMAP=hu" > /etc/vconsole.conf
sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
locale-gen
hostnamectl set-hostname alarm
timedatectl set-timezone Europe/Zurich

# Configure chrony NTP client (works natively with NetworkManager without systemd-networkd)
systemctl disable systemd-timesyncd.service ntpd.service 2>/dev/null || true
pacman -S --noconfirm chrony
sed -i 's/^pool .*/pool 0.ch.pool.ntp.org iburst/' /etc/chrony.conf
systemctl enable chronyd.service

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

# Deploy Display Manager, Minimal XFCE Desktop, NetworkManager & Utilities
pacman -S --needed --noconfirm ly xfce4 xorg-server xorg-xinit pipewire wireplumber mesa mesa-utils vulkan-broadcom vulkan-mesa-layers networkmanager network-manager-applet wget firefox git usbutils dosfstools archlinux-wallpaper

# Route Xorg primary GPU output to vc4 so Mesa/V3D GLX initializes cleanly
mkdir -p /etc/X11/xorg.conf.d
cat << 'XORG_EOF' > /etc/X11/xorg.conf.d/99-vc4.conf
Section "OutputClass"
    Identifier "vc4"
    MatchDriver "vc4"
    Driver "modesetting"
    Option "PrimaryGPU" "true"
EndSection
XORG_EOF

# Prevent xfwm4 from crashing on GLX_EXT_texture_from_pixmap during first session init
mkdir -p /home/alarm/.config/xfce4/xfconf/xfce-perchannel-xml
cat << 'XFCE_EOF' > /home/alarm/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="use_compositing" type="bool" value="false"/>
    <property name="vblank_mode" type="string" value="xpresent"/>
  </property>
</channel>
XFCE_EOF
chown -R alarm:alarm /home/alarm/.config

# Set Hungarian keyboard layout for Xorg / XFCE
cat << 'KBD_EOF' > /etc/X11/xorg.conf.d/00-keyboard.conf
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "hu"
EndSection
KBD_EOF

systemctl enable ly@tty2.service
systemctl disable getty@tty2.service

# Disable netctl and enable Network Manager
systemctl disable netctl@*.service 2>/dev/null || true
systemctl enable NetworkManager.service

# Clean /boot FAT32 dirty bit before final reboot
sync
umount /boot && fsck.fat -a /dev/mmcblk0p1 && mount /boot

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

print_box()
{
	local color="$1"
	shift
	local lines=("$@")
	local min_width="${BAR_WIDTH:-85}"
	local max_len=0

	for line in "${lines[@]}"; do
		(( ${#line} > max_len )) && max_len=${#line}
	done

	local width=$(( max_len + 8 ))
	(( width < min_width )) && width=$min_width
	local inner=$(( width - 8 ))

	local border
	printf -v border '%*s' "$width" ''
	border=${border// /#}

	print_color "$border" "$color"
	for line in "${lines[@]}"; do
		local pad=$(( inner - ${#line} ))
		print_color "### ${line}$(printf '%*s' "$pad" '') ###" "$color"
	done
	print_color "$border" "$color"
}

print_title()
{
	print_box "green" \
		"Welcome to the Arch Linux Deploy Script for Raspberry Pi 4 / 4B / 5!" \
		"Usage Sample: sudo bash $0 sda" \
		"Author: Máté Gál          Contact: gal.mateo@protonmail.com"
	echo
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
