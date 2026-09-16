import csv
from Bio import Entrez
import xml.etree.ElementTree as ET

# Always tell NCBI who you are so they can contact you if there's an issue
Entrez.email = "gal.mateo@protonmail.com" 

def search_pubmed(query, max_results=10):
    """Searches PubMed and returns a list of PMIDs (PubMed IDs)."""
    print(f"Searching PubMed for: '{query}'...")
    handle = Entrez.esearch(db="pubmed", term=query, retmax=max_results, sort="relevance")
    record = Entrez.read(handle)
    handle.close()
    return record["IdList"]

def fetch_details(pmid_list):
    """Fetches details for a list of PMIDs and returns the XML string."""
    if not pmid_list:
        return None
    pmids = ",".join(pmid_list)
    print(f"Fetching details for {len(pmid_list)} articles...")
    handle = Entrez.efetch(db="pubmed", id=pmids, retmode="xml")
    xml_data = handle.read()
    handle.close()
    return xml_data

def parse_and_save_csv(xml_data, filename="pubmed_results.csv"):
    """Parses the XML data and saves the extracted fields to a CSV file."""
    if not xml_data:
        print("No data to save.")
        return

    root = ET.fromstring(xml_data)
    
    with open(filename, mode="w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file)
        # Write CSV Header
        writer.writerow(["PMID", "Title", "Journal", "Year", "Abstract"])

        # Loop through each article in the XML
        for article in root.findall(".//PubmedArticle"):
            pmid = article.find(".//PMID").text
            
            # Extract Title
            title_node = article.find(".//ArticleTitle")
            title = title_node.text if title_node is not None else "No Title"
            
            # Extract Journal Name
            journal_node = article.find(".//Journal/Title")
            journal = journal_node.text if journal_node is not None else "Unknown Journal"
            
            # Extract Publication Year
            year_node = article.find(".//JournalIssue/PubDate/Year")
            if year_node is None:
                # Fallback if only a MedlineDate string is provided
                year_node = article.find(".//JournalIssue/PubDate/MedlineDate")
            year = year_node.text[:4] if year_node is not None else "Unknown"

            # Extract Abstract Text
            abstract_paragraphs = article.findall(".//AbstractText")
            abstract = " ".join([p.text for p in abstract_paragraphs if p.text])
            if not abstract:
                abstract = "No Abstract Available"

            # Write row to CSV
            writer.writerow([pmid, title, journal, year, abstract])
            
    print(f"Successfully saved results to '{filename}'!")

if __name__ == "__main__":
    # Define your search parameters
    SEARCH_QUERY = "stiff person syndrome"
    MAX_ARTICLES = 5
    OUTPUT_FILE = "stiff_person_syndrome.csv"
    
    # Run the pipeline
    id_list = search_pubmed(SEARCH_QUERY, max_results=MAX_ARTICLES)
    
    if id_list:
        xml_results = fetch_details(id_list)
        parse_and_save_csv(xml_results, filename=OUTPUT_FILE)
    else:
        print("No articles found matching the query.")
