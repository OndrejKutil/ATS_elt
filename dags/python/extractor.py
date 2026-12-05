"""Extract job postings from Greenhouse and Ashby job boards.

One run fetches every verified company in companies.json and writes three things:

  data/extracted/dt=YYYY-MM-DD/<slug>__<run_id>.json.gz  one snapshot per company
  data/runs/<run_id>.jsonl                               one log row per company
  data/runs/<run_id>.meta.json                           the run's terminal record

Snapshots and log rows share a run_id, which is what lets downstream models
join "what the board looked like" to "how the fetch went".

Each snapshot records which ATS it came from ("ats"), because the job payload
differs per ATS and staging parses each one separately. The run log does not:
company slugs are unique across ATSes, and the run log's BigQuery table has an
explicit schema that a new field would break.

dt is the UTC date of the run's start, so every file from one run lands in a
single partition even if the run straddles midnight. The run_id in the
filename keeps two runs on the same day from overwriting each other.
"""

import asyncio
import gzip
import json
import os
import sys
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path

import requests
from tqdm.asyncio import tqdm_asyncio

# Resolved from this file's location (dags/python/), not the working
# directory, so the extractor behaves the same wherever it is launched from.
REPO_ROOT: Path = Path(__file__).resolve().parents[2]
DATA_DIR_PATH: Path = REPO_ROOT / "data"

COMPANIES_JSON_PATH: Path = REPO_ROOT / "companies.json"
EXTRACTED_DIR_PATH: Path = DATA_DIR_PATH / "extracted"
RUNS_DIR_PATH: Path = DATA_DIR_PATH / "runs"

# Both APIs return {"jobs": [...]}, so job counting and the ok / ok_empty
# distinction below work the same for either.
BOARD_URLS = {
    "greenhouse": "https://boards-api.greenhouse.io/v1/boards/{slug}/jobs?content=true",
    "ashby": "https://api.ashbyhq.com/posting-api/job-board/{slug}?includeCompensation=true",
}
REQUEST_TIMEOUT_SECONDS = 10


class Extractor:
    """Fetches every verified company's job board and records the run.

    One instance runs one extraction at a time: run() stamps the run's id,
    start time and log path onto the instance, and the worker methods read
    them from there.
    """

    def __init__(
        self,
        companies_json_path: Path = COMPANIES_JSON_PATH,
        extracted_dir_path: Path = EXTRACTED_DIR_PATH,
        runs_dir_path: Path = RUNS_DIR_PATH,
    ):
        self.companies_json_path = companies_json_path
        self.extracted_dir_path = extracted_dir_path
        self.runs_dir_path = runs_dir_path

        # Guards the run log only. Every worker appends to the same file, so
        # writes must be serialised; snapshots need no lock because each
        # company writes to its own path.
        self._log_lock = threading.Lock()

        # Per-run state, set by run().
        self.run_id: str | None = None
        self.run_started_at: str | None = None
        self.run_dt: str | None = None
        self.run_log_path: Path | None = None
        self.partition_dir: Path | None = None

        self.runs_dir_path.mkdir(parents=True, exist_ok=True)
        self.extracted_dir_path.mkdir(parents=True, exist_ok=True)

    # ------------------------------------------------------------------
    # Company list
    # ------------------------------------------------------------------

    def _get_companies(self) -> list[tuple[str, str]]:
        """Return (slug, ats) for every company marked verified in companies.json.

        Entries without an "ats" field are Greenhouse, the original source.
        Unverified entries are slugs kept for the record (tried and failed, or
        retired), so they are skipped here.
        """
        with open(self.companies_json_path, "r") as f:
            payload: dict = json.load(f)

        companies = [
            (company["slug"], company.get("ats", "greenhouse"))
            for company in payload.get("companies")
            if company.get("verified") is True
        ]

        # company_slug is the key everywhere downstream (run log, lifecycle,
        # marts), so it must stay unique across ATSes, not just within one.
        slugs = [slug for slug, _ in companies]
        duplicates = {s for s in slugs if slugs.count(s) > 1}
        if duplicates:
            raise ValueError(f"Duplicate slugs in companies.json: {sorted(duplicates)}")

        unknown = {ats for _, ats in companies if ats not in BOARD_URLS}
        if unknown:
            raise ValueError(f"Unknown ats in companies.json: {sorted(unknown)}")

        return companies

    # ------------------------------------------------------------------
    # Fetching and writing one company's snapshot
    # ------------------------------------------------------------------

    def _fetch_sync(self, url: str) -> dict:
        """Blocking GET of one company's board. Raises on any non-200."""
        response = requests.get(url, timeout=REQUEST_TIMEOUT_SECONDS)
        if response.status_code != 200:
            raise Exception(
                f"Failed to fetch data from {url}. Status code: {response.status_code}"
            )
        return response.json()

    def _write_sync(self, result: dict, slug: str, ats: str) -> None:
        """Write one company's snapshot, gzipped, into the run's dt partition."""
        # No lock: every company writes its own path, so threads never share a file.
        now = datetime.now(timezone.utc).isoformat()
        final_path = self.partition_dir / f"{slug}__{self.run_id}.json.gz"
        tmp_path = self.partition_dir / f"{slug}__{self.run_id}.json.gz.tmp"

        output = {
            "run_id": self.run_id,
            "company": slug,
            "ats": ats,
            "extracted_at": now,
            "data": result,
        }

        # Write to .tmp first so readers never see a partial file: the snapshot
        # only appears under its real name once it is complete and on disk.
        # fsync before the rename, and the rename before the log row that
        # attests to this file -- a plain write can sit unwritten in memory, so
        # on power loss the durable log row could outlive the snapshot it
        # claims exists.
        with tmp_path.open("wb") as f:
            # GzipFile must close before the fsync so its trailer is in the buffer.
            with gzip.GzipFile(fileobj=f, mode="wb") as gz:
                gz.write(json.dumps(output).encode("utf-8"))
            f.flush()
            os.fsync(f.fileno())

        os.replace(tmp_path, final_path)

        # The rename itself lives in the directory, not the file, so it needs
        # its own fsync to survive power loss. POSIX only: Windows cannot open
        # a directory as a file, and NTFS journals the rename itself.
        if os.name == "posix":
            dir_fd = os.open(self.partition_dir, os.O_RDONLY)
            try:
                os.fsync(dir_fd)
            finally:
                os.close(dir_fd)

    # ------------------------------------------------------------------
    # Run log
    # ------------------------------------------------------------------

    def _log_row(
        self,
        slug: str,
        status: str,
        job_count: int | None,
        error: str | None,
    ) -> dict:
        """Build one run-log row.

        extracted_at is the run's start time and is identical across every row
        in a run; logged_at is when this particular company finished.
        """
        return {
            "run_id": self.run_id,
            "extracted_at": self.run_started_at,
            "logged_at": datetime.now(timezone.utc).isoformat(),
            "slug": slug,
            "status": status,
            "job_count": job_count,
            "error": error,
        }

    def _append_run_log_line(self, row: dict) -> None:
        """Append one company's outcome, durably, the moment it is known."""
        line = json.dumps(row)
        # Locked: every worker appends to this one file, so unserialised writes
        # could interleave mid-line. fsync'd so a mid-run death still leaves the
        # rows for companies that actually finished.
        with self._log_lock:
            with self.run_log_path.open("a", encoding="utf-8") as f:
                f.write(line + "\n")
                f.flush()
                os.fsync(f.fileno())

    def _write_run_meta(
        self,
        expected_companies: int,
        completed: bool,
        results: list | None = None,
    ) -> None:
        """Write the run's terminal record.

        A success-only log cannot tell a failed company from a run that was cut
        off before reaching it -- absence means both. This file is the positive
        assertion of completeness: written as 'running' up front (so an aborted
        run still proves it happened and how much it intended to do), rewritten
        as 'completed' only after gather returns. A reader treats a run as whole
        only when status == 'completed' and logged_companies == expected_companies.
        """
        meta = {
            "run_id": self.run_id,
            "extracted_at": self.run_started_at,
            "expected_companies": expected_companies,
            "status": "completed" if completed else "running",
            "completed_at": datetime.now(timezone.utc).isoformat() if completed else None,
        }

        if results is not None:
            meta["logged_companies"] = len(results)
            meta["failed_companies"] = sum(1 for r in results if isinstance(r, Exception))

        # Overwrites the 'running' marker written before the run started, so
        # the file is a current-state marker rather than a history.
        (self.runs_dir_path / f"{self.run_id}.meta.json").write_text(
            json.dumps(meta, indent=4),
            encoding="utf-8",
        )

    # ------------------------------------------------------------------
    # Orchestration
    # ------------------------------------------------------------------

    def _fetch_write_sync(self, url: str, slug: str, ats: str) -> int:
        """Fetch, persist and log one company. Runs in a worker thread.

        The log row is written here, the instant the outcome is known, rather
        than in a batch after every company finishes -- otherwise a run that
        dies midway leaves snapshots on disk with no record they were taken.
        """
        try:
            data = self._fetch_sync(url)
            self._write_sync(data, slug, ats)
            job_count = len(data.get("jobs") or [])
            # ok_empty means the board was read successfully and was empty --
            # a genuine "no open roles", not a failed fetch. Downstream models
            # need that distinction to infer a posting has closed.
            status = "ok" if job_count else "ok_empty"
        except Exception as exc:
            self._append_run_log_line(self._log_row(slug, "failed", None, str(exc)))
            # Re-raise so gather(return_exceptions=True) still collects it and
            # run() can report the failure.
            raise

        self._append_run_log_line(self._log_row(slug, status, job_count, None))
        return job_count

    async def run(self) -> list:
        """Run one full extraction and return the per-company results."""
        started = datetime.now(timezone.utc)
        self.run_id = str(uuid.uuid4())
        self.run_started_at = started.isoformat()
        # Partition by the run's start date, not each file's write time, so a
        # run crossing midnight UTC still lands in exactly one partition.
        self.run_dt = started.date().isoformat()
        self.run_log_path = self.runs_dir_path / f"{self.run_id}.jsonl"

        self.partition_dir = self.extracted_dir_path / f"dt={self.run_dt}"
        self.partition_dir.mkdir(parents=True, exist_ok=True)

        companies = self._get_companies()

        # Claim the run before doing any work, so an aborted run still leaves
        # evidence it started and how many companies it meant to cover.
        self._write_run_meta(len(companies), completed=False)

        # requests is blocking, so each company runs on its own thread.
        tasks = [
            asyncio.to_thread(
                self._fetch_write_sync,
                BOARD_URLS[ats].format(slug=slug),
                slug,
                ats,
            )
            for slug, ats in companies
        ]

        results = await tqdm_asyncio.gather(
            *tasks,
            desc="Extracting jobs",
            total=len(tasks),
            return_exceptions=True,
        )

        # gather preserves input order, so results line up with companies.
        failures = [
            (slug, error)
            for (slug, _), error in zip(companies, results)
            if isinstance(error, Exception)
        ]
        if failures:
            print(f"\n{len(failures)}/{len(tasks)} companies failed:")
            for slug, error in failures:
                print(f"  {slug}: {error}")

        # Only now is the run known to be complete.
        self._write_run_meta(len(companies), completed=True, results=results)

        return results


if __name__ == "__main__":
    results = asyncio.run(Extractor().run())
    failed = sum(isinstance(r, Exception) for r in results)
    if failed > len(results) / 2:
        sys.exit(1)