# Design note: nightly invoice export

## Summary

The billing service will export each day's invoices to the finance team's storage bucket every night at
02:00 UTC. The export replaces the CSV file that finance staff now download by hand each morning.

## Volume

The service issues about 1,200 invoices an hour during the 8 peak hours and about 400 an hour during the
other 16 hours. A day therefore has 1,200 x 8 + 400 x 16 = 12,800 invoices. The export reads them in pages
of 1,000, so a full day takes 13 database queries.

## Format

The job writes one CSV file per day, named `invoices-YYYY-MM-DD.csv`. Each row holds the invoice ID, the
customer ID, the amount in cents and the currency code. Amounts stay in cents so that no rounding happens
during the export.

## Failure handling

If a run fails, the scheduler retries the whole run up to three times, five minutes apart. Retries are safe
because each run starts with `POST /exports`, and POST requests are idempotent, so a retry cannot create a
second export file for the same day. An alert goes to the billing on-call engineer if no file exists in the
bucket by 03:00 UTC.

## Rollout

For one week the job runs in shadow mode: it writes its files to a separate folder, and a script compares
their row counts with the files finance downloads by hand. Finance switches to the new files after seven
days in a row with equal counts.
