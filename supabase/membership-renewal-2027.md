# 2027 membership renewal

Apply `patch-044-membership-renewal-2027.sql` before deploying the notice. It enrolls profiles already present at first application, without deleting data. Profiles created later are not included. Announce the deadline and verify that it does not extend any earlier applicable retention deadline. Verify the terms and provide a contact for withdrawal before rollout.

The deadline is exclusive at 2027-02-26 00:00 KST (2027-02-25 15:00 UTC). Confirm the notice with a test account and ensure at least one approved administrator renews.

After the deadline, run `ops-membership-renewal-2027-purge.sql` in the SQL Editor with its default preview setting. Review the count, the exact scope, and affected team leadership. Review free text (booking reasons, team names, historical notes and unmatched roster names), the original Notion source, exports, logs and backups for identifying data. The SQL handles linked rows, not those independent copies or free-text identifiers. Do not restore purged records into the live app from backups.

After reviewing, change `apply_purge` to `true` in the SQL Editor to perform the transaction. A missing retained administrator or an unexpected foreign-key dependency aborts the transaction. Inspect the removal count and rerun the preview to verify no non-renewed accounts remain. No deletion is scheduled automatically.
