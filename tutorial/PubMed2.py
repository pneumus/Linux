import csv
import time
from Bio import Entrez
import xml.etree.ElementTree as ET

# Always set your email for NCBI identification
Entrez.email = "your.email@example.com"

def search_pubmed_free(query, max_results=5):
    """Searches PubMed specifically filtering for articles with Free Full Text."""
    # Adding the [Filter] tag forces PubMed to only return papers we can legally extract full text for
    full_query = f"{query} AND free full text[Filter]"
    print(f"Searching PubMed for: '{full_query}'...")
    
    handle = Entrez.esearch(db="pubmed", term=full_query, retmax=max_results, sort="relevance")
    record = Entrez.read(handle)
    handle.close()
    return record["IdList"]

def get_pmc_id(pmid):
    """Converts a PubMed ID (PMID) to a PubMed Central ID (PMCID) needed for full text."""
    try:
        handle = Entrez.elink(dbfrom="pubmed", db="pmc", id=pmid)
        record = Entrez.read(handle)
        handle.close()
        
        # Extract the link to the PMC database
        link_set = record[0]["LinkSetDb"]
        if link_set:
            pmcid = link_set[0]["Link"][0]["Id"]
            return pmcid
    except Exception:
        pass
    return None

def fetch_full_text(pmcid):
    """Fetches the full XML record from the PMC database and extracts body text."""
    print(f"Fetching full text for PMCID: PMC{pmcid}...")
    try:
        # Querying the 'pmc' database instead of 'pubmed' returns the full paper body
        handle = Entrez.efetch(db="pmc", id=pmcid, rettype="full", retmode="xml")
        xml_data = handle.read()
        handle.close()
        
        root = ET.fromstring(xml_data)
        
        # Find the <body> tag in the PMC XML structure where the actual text lives
        body_node = root.find(".//body")
        if body_node is not None:
            # Join all paragraph text within the body together
            paragraphs = body_node.findall(".//p")
            full_text = " ".join([p.text for p in paragraphs if p.text])
            return full_text
    except Exception as e:
        print(f"Error fetching PMC{pmcid}: {e}")
    return "Full text extraction failed or not available in XML format."

if __name__ == "__main__":
    SEARCH_QUERY = "stiff person syndrome"
    id_list = search_pubmed_free(SEARCH_QUERY, max_results=3)
    
    # Prepare CSV file
    with open("stiff_person_syndrome_2.csv", mode="w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file)
        writer.writerow(["PMID", "PMCID", "Full Text Body"])
        
        for pmid in id_list:
            pmcid = get_pmc_id(pmid)
            if pmcid:
                full_text = fetch_full_text(pmcid)
                writer.writerow([pmid, f"PMC{pmcid}", full_text])
                print(f"Saved full text for PMID {pmid}")
            else:
                writer.writerow([pmid, "N/A", "No open-access PMC version found."])
                print(f"PMID {pmid} has no free PMC full text.")
            
            # Respect NCBI rate limits (3 requests per second max without API key)
            time.sleep(0.5)

    print("\nProcess finished! Results saved to 'pubmed_full_text_results.csv'.")
