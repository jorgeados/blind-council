VERDICT: FLAWED
CONFIDENCE: high

## Errors
- **"A day therefore has 1,200 x 8 + 400 x 16 = 12,800 invoices. The export reads them in pages of 1,000, so a full day takes 13 database queries."**
  `1,200 × 8 = 9,600` and `400 × 16 = 6,400`, which sums to `16,000` invoices per day, not `12,800`. At 1,000 invoices per page, a full day takes 16 queries (or 17 if pagination fetches until a partial/empty page is returned), not 13.
- **"Retries are safe because each run starts with `POST /exports`, and POST requests are idempotent, so a retry cannot create a second export file for the same day."**
  Per HTTP semantics (RFC 9110 §9.2.2), `POST` is explicitly *not* idempotent (`PUT`, `DELETE`, and safe methods like `GET` are). Calling `POST /exports` on retry provides no idempotency guarantee unless the server explicitly implements deduplication or atomic overwrite keyed by the target export date.

## Missing
- **Definition of a "day" and query predicates:** Which timestamp field selects an invoice (`created_at`, `issued_at`, `finalized_at`), the exact cutoff (`[00:00:00, 24:00:00) UTC` of the previous day), whether `YYYY-MM-DD` in the filename reflects the invoice date or the run date, and whether finance's current manual export uses UTC or a local timezone.
- **Invoice state filtering and late changes:** Which invoice states are exported (e.g., excluding drafts or voided invoices) and how adjustments, voids, or backdated invoices occurring after 02:00 UTC are handled.
- **Pagination stability:** How pages of 1,000 are fetched. Without deterministic ordering and cursor/keyset pagination (rather than raw `OFFSET`), concurrent writes at 02:00 UTC can shift rows across page boundaries, causing duplicates or omissions.
- **Atomicity of bucket writes:** Whether the CSV is uploaded atomically once complete. If rows are streamed directly to the final object key and a run fails mid-way, a partial file will exist in the bucket—preventing the 03:00 UTC "no file exists" alert from firing while leaving finance with truncated data.
- **Schema parity with the manual CSV:** Confirmation that downstream finance tooling accepts a four-column file with no invoice date/timestamp column, whether a header row is included, and how non-two-decimal currencies (e.g., JPY with 0 decimals, KWD with 3) are represented if multi-currency includes them.

## Disagreements
- **Validating shadow runs by row count alone:** Equal row counts are too weak an acceptance criterion for financial data. A bug in amount scaling (dollars vs. cents), column ordering, customer ID mapping, or pagination duplicates paired with omissions can still produce matching counts. Shadow validation should diff actual row contents—or at minimum verify matching invoice ID sets and per-currency amount sums.
- **Alerting solely on file absence at 03:00 UTC:** Waiting until 03:00 UTC to check only whether a file exists hides partial/corrupt files and delays alerting by ~40 minutes after all three retries have already failed. Keep the 03:00 UTC check as a dead-man's switch (In case the scheduler never fires), but also alert immediately when the final retry fails.

## Would change
1. Update the volume calculation to `16,000` invoices/day and `16–17` paginated queries.
2. Replace the `POST` idempotency claim with explicit date-keyed idempotency: invoke `PUT /exports/{YYYY-MM-DD}` (passing the target date explicitly so manual re-runs work safely) and upload `invoices-YYYY-MM-DD.csv` atomically only after all pages are read, cleanly overwriting any prior attempt.
3. Specify the exact SQL filter (timestamp column, UTC date range, eligible invoice statuses) and deterministic keyset pagination (`ORDER BY id`).
4. Expand the shadow comparison script to verify invoice IDs and per-currency amount totals (or full sorted CSV diffs), and alert on terminal job failure in addition to the 03:00 UTC missing-file check.

## Strongest part
- Exporting integer minor units paired with explicit currency codes to avoid rounding errors, running a shadow comparison period with a clear cutover rule before disrupting finance's workflow, and including a 03:00 UTC dead-man's-switch check on the output bucket (which catches silent scheduler failures that job-level error handlers miss).
