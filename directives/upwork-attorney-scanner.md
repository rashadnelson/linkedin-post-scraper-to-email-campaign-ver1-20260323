# Directive: Upwork Attorney Job Scanner with AI Automation Analysis

## Goal

Daily automated scanning of Upwork for jobs posted by attorneys and law firms, with AI analysis (gpt-4o) to identify automation opportunities the attorney hasn't asked for, and formatted output to both Google Sheets (structured data) and Google Docs (daily review document).

## Architecture

**Approach C (Full-Featured):**
- Dual output: Google Sheet (structured leads + scanned log) + Google Doc (formatted daily review)
- Heuristic pre-filtering in Code node (free) + gpt-4o deep analysis
- n8n static data dedup to prevent re-processing across runs
- Retry logic on HTTP Request nodes for error resilience

## Inputs

| Input | Source | Notes |
|-------|--------|-------|
| Apify API token | n8n HTTP Request query param | For Upwork scraping |
| OpenAI API key | n8n HTTP Request header | For gpt-4o analysis |
| Google OAuth2 | n8n credential system | For Sheets and Docs |

## Search Keywords

`attorney`, `lawyer`, `law firm`, `legal counsel`, `paralegal`, `legal`

These are passed as a combined OR query to the Apify actor.

## Apify Actor

- **Actor:** Upwork Job Scraper by Neatrat (`neatrat/upwork-job-scraper`)
- **API endpoint:** `POST https://api.apify.com/v2/acts/neatrat~upwork-job-scraper/runs`
- **Docs:** https://apify.com/neatrat/upwork-job-scraper
- **Pricing:** $25/month + usage
- **Features:** In-house cookies (no login needed), CAPTCHA bypass, location filtering, job age filtering
- **Input:** Accepts search queries, raw Upwork URLs, and various filters
- **Output:** Job objects with title, description, URL, budget, skills, client info, etc.

**Important:** Verify the exact input field names against the actor's input schema on Apify before first run. The workflow uses a reasonable default input structure.

## Workflow Steps

### Step 1: Schedule Trigger
- Cron: `0 8 * * *` (daily at 8:00 AM)
- User can adjust in n8n UI

### Step 2: Start Apify Scraper
- POST to Apify API with `waitForFinish=300` (waits up to 5 min for results)
- Sends search query for legal keywords
- Response includes `defaultDatasetId` for retrieving results

### Step 3: Get Scraping Results
- GET dataset items from Apify using the `defaultDatasetId`
- Returns array of job objects

### Step 4: Parse & Dedup
- Normalize field names from Apify response (handles multiple possible field names)
- Dedup against n8n workflow static data (persists across runs, capped at 5000 URLs)
- Output only new, unseen jobs

### Step 5: Check for New Jobs
- IF node: checks if any new jobs remain after dedup
- If none, workflow ends gracefully

### Step 6: Prepare OpenAI Request Body
- Constructs the gpt-4o request payload for each job
- System prompt instructs the model to act as an n8n automation consultant
- Includes the full list of automatable legal work patterns
- Enforces JSON-only response

### Step 7: OpenAI Analysis (gpt-4o)
- POST to `https://api.openai.com/v1/chat/completions`
- Uses `response_format: { type: "json_object" }` for guaranteed valid JSON
- Temperature: 0.3 (deterministic, consistent results)
- Retry on fail: 3 attempts, 2 second delay

### Step 8: Parse AI Response & Update Seen
- Parses the structured JSON from OpenAI
- Combines AI analysis with original job data
- Updates n8n static data to mark all analyzed URLs as seen
- Caps static data at 5000 entries to prevent unbounded growth

### Step 9a: Log All Scanned (branch 1)
- Google Sheets: Append ALL analyzed jobs to "Scanned" tab
- Fields: date_scanned, title, url, is_automatable, confidence, budget

### Step 9b: Filter Automatable (branch 2)
- IF node: `is_automatable == true` AND `confidence` is "high" or "medium"

### Step 10: Save Qualifying Leads
- Google Sheets: Append qualifying jobs to "Leads" tab
- Fields: date_scanned, title, url, budget, skills, confidence, automation_opportunities, outreach_summary

### Step 11: Format Daily Report
- Code node aggregates all qualifying leads into a formatted text report
- Date header, per-job entries with title, confidence, opportunities, outreach pitch
- Newest report inserted at position 1 (top of document)

### Step 12: Update Google Doc
- Google Docs Update: Insert text at index 1 (body, beginning)
- Newest daily report always appears at top

## Outputs

1. **Google Sheet "Leads" tab:** Structured lead data for sorting, filtering, tracking outreach
2. **Google Sheet "Scanned" tab:** Log of all scanned jobs (automatable or not)
3. **Google Doc:** Daily formatted review document (newest at top)

## OpenAI System Prompt

```
You are an expert n8n automation consultant analyzing legal industry job postings from Upwork. Your task is to identify automation opportunities in the work described, even though the attorney is NOT asking for automation.

Analyze the job description and determine if any of the work described could be handled by n8n automation workflows. Look for these common automatable patterns in legal work:

- Document processing, renaming, organizing, converting (PDF, DOCX)
- Email triage, sorting, flagging, auto-responses
- Client intake form processing to CRM or spreadsheet
- Data entry from documents into spreadsheets or databases
- Calendar and scheduling automation
- Invoice generation and payment tracking
- Court filing deadline tracking and reminders
- Contract or document template generation
- Web scraping for legal research
- Recurring report generation
- Notification and alert systems
- File management and cloud storage organization
- API integrations between legal tools (Clio, MyCase, PracticePanther, etc.)

You MUST respond with valid JSON only. No markdown, no backticks, no preamble.
```

## Expected AI Response Schema

```json
{
  "is_automatable": true,
  "confidence": "high",
  "automation_opportunities": [
    {
      "opportunity": "What can be automated",
      "n8n_approach": "Specific n8n nodes/workflow that would handle this"
    }
  ],
  "outreach_summary": "2-3 sentence pitch...",
  "job_title": "Original job title",
  "job_url": "Original job URL"
}
```

## Setup Requirements

Before activating the workflow, the user must:

1. **Create a Google Sheet** with two tabs:
   - "Leads" — columns: date_scanned, title, url, budget, skills, confidence, automation_opportunities, outreach_summary
   - "Scanned" — columns: date_scanned, title, url, is_automatable, confidence, budget
2. **Create a Google Doc** (empty, for daily reports)
3. **Configure in n8n UI:**
   - Replace `YOUR_APIFY_TOKEN` in Apify HTTP Request nodes (query parameter)
   - Replace `YOUR_OPENAI_API_KEY` in OpenAI HTTP Request node (Authorization header)
   - Set Google Sheet document ID and sheet names in all Google Sheets nodes
   - Set Google Doc URL in the Google Docs node
   - Connect Google OAuth2 credentials to Sheets and Docs nodes
4. **Verify Apify actor input:** Check https://apify.com/neatrat/upwork-job-scraper/input-schema and adjust the request body in "Start Apify Scraper" node if field names differ

## Success Criteria

- Workflow runs daily without manual intervention
- No duplicate job processing across runs (static data dedup)
- AI correctly identifies automation opportunities in legal work
- Leads sheet contains actionable data for outreach
- Doc provides readable daily review with newest entries at top

## Edge Cases

| Case | Handling |
|------|----------|
| Empty Apify results | IF node ends workflow gracefully |
| API rate limits | retryOnFail=true, maxTries=3, 2s delay |
| Malformed AI response | Code node catches JSON parse errors, defaults to is_automatable=false |
| First run (empty sheet) | Static data starts empty; no dedup needed |
| Static data growth | Capped at 5000 URLs (removes oldest) |
| Very long descriptions | Truncated to 2000 chars for API calls |
| Apify actor input mismatch | User must verify against actor's input schema |

## Cost Estimates (daily)

| Component | Estimated Cost |
|-----------|---------------|
| Apify (50-100 jobs) | ~$0.10-0.50 |
| OpenAI gpt-4o (50-100 jobs) | ~$0.50-2.50 |
| Google APIs | Free (within quota) |
| **Total** | **~$0.60-3.00** |

## Learnings & Notes

(Updated after deployment and testing)

- n8n workflow ID: TBD
- Apify actor input field names: TBD (verify against schema)
- Google Sheet ID: TBD
- Google Doc ID: TBD
