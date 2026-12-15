VERDICT: FLAWED
CONFIDENCE: high

## Errors

- “1,200 x 8 + 400 x 16 = 12,800 invoices.” The calculation gives **16,000 invoices**: 9,600 during peak hours plus 6,400 during other hours.
- “A full day takes 13 database queries.” At 1,000 invoices per page, 16,000 invoices require **16 data-page queries**. The implementation may need additional queries to detect completion.
- “POST requests are idempotent, so a retry cannot create a second export file for the same day.” POST is not inherently idempotent. This endpoint could implement idempotency, but the document provides no such guarantee. A fixed filename alone does not establish safe retries.

## Missing

- The definition of “each day,” including its timezone and date boundaries.
- A consistent selection and pagination strategy that prevents skipped or repeated invoices when records change during export.
- Explicit retry behavior: how requests identify the same export date and how incomplete uploads are prevented from appearing as finished files.
- An alert condition that verifies a complete file for the expected date. File existence alone does not establish successful export.

## Disagreements

Equal row counts for seven consecutive days are insufficient grounds for switching finance to the new files. Two files can have equal counts while containing different invoices or incorrect amounts. For example, replacing one invoice with a duplicate preserves the count.

## Would change

1. Correct the daily volume to 16,000 invoices and the data-page count to 16.
2. Replace the POST claim with an explicit guarantee: repeated requests for the same export date produce one complete, consistently defined export.
3. Define the daily selection window, consistent pagination, and publication of completed files. Alert if the expected date’s complete export is unavailable.
4. During shadow mode, compare invoice IDs and every exported field, and check for duplicate IDs. Keep the seven-day requirement.

## Strongest part

The daily filename, integer-cent amounts, bounded retries, alert deadline, and shadow rollout form a practical foundation. Keeping amounts in cents avoids introducing rounding during export, provided the source amounts already use that representation.