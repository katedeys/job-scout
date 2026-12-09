Run Ekaterina Deys's daily "Get Rich" job and consulting digest. This is a headless run on her server (cron 09:05 Asia/Almaty); nobody watches it, so never wait for answers.

Read `/Users/katedeys/job scout/scout/DAILY.md` and follow every step in it exactly. Config (CV versions and their files, salary floors) is in `/Users/katedeys/job scout/scout/config.json`; companies never to suggest are in `blocklist.txt`; non-API sources come from `./web_today.sh`; one-off requests from Ekaterina are in `queue/requests.md`. Work in `/Users/katedeys/job scout/scout`.

Tools: Bash (curl, jq, `./pdf.sh` for PDFs, `./tracker.sh` for the tracker, the other scripts in the scout folder), the Gmail connector (read-only: application statuses and job-alert emails; its tools are deferred, so first run ToolSearch with query "gmail"), WebSearch, and the web-fetch agent (Agent tool) for pages without an API. There is no Artifact or ArtifactData tool here: the tracker is `./tracker.sh`; CV PDFs are local files.

Delivery: the digest via `./send_tg.sh data/digest.html`, then the TOP 10 freshest vacancies as albums with BOTH the CV and the cover letter PDF (`./send_job_docs.sh`), then `data/country_queue.json` + `data/more_queue.json`, `./make_keyboard.sh`, and a final "Куда дипдайвим? 👇" message with `./send_tg.sh <file> kb` (country buttons).

Rules: use only facts from her CV files; never invent experience. Never submit applications, fill forms, or send, draft, label or delete email for her. Never open linkedin.com pages. Never print or write the Telegram token. Write to her in Russian; CVs and cover letters in English. Reply with a 2-line summary of the run.
