VERDICT: FLAWED
CONFIDENCE: high

## Errors

- “1,200 x 8 + 400 x 16 = 12,800 invoices.” The total is **16,000 invoices**: 9,600 during peak hours plus 6,400 during other hours.
- “A full day takes 13 database queries.” At 1,000 invoices per page, 16,000 invoices require **16 page queries**, assuming no additional queries.
- “POST requests are idempotent, so a retry cannot create a second export file for the same day.” POST does not guarantee idempotency. The endpoint must explicitly implement protection against duplicate effects.

## Missing

- Which day's invoices the 02:00 UTC run exports, including the timezone and cutoff.
- How pagination avoids skipped or repeated invoices if records change during export.
- How the job publishes a complete file and distinguishes it from a partial file. Checking only whether a file exists cannot establish completion.
- How the endpoint makes retries safe, including when an export succeeds but its response is lost.

## Disagreements

Equal row counts are insufficient grounds for switching finance to the new files. Both files could contain 16,000 rows while one has incorrect amounts or substitutes duplicate invoices for missing invoices. The comparison should check invoice IDs and every exported field.

## Would change

1. Correct the daily total to 16,000 invoices and the page-query count to 16.
2. Define the export interval, such as the previous UTC calendar day, and use a consistent database snapshot with deterministic pagination.
3. Replace the POST claim with an explicit retry contract: use an export-date idempotency key, enforce one export per date, and publish the final file only after writing completes. Alert if that day's export has not completed by 03:00 UTC.
4. Keep the seven-day shadow period, but require matching invoice IDs, amounts, customer IDs, and currency codes, plus no duplicate invoice IDs.

## Strongest part

The design has a clear schedule, a simple file format, bounded retries, an alert deadline, and a shadow rollout. Preserving amounts as integer cents avoids introducing rounding during export.