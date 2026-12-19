# v0.8.4

- Run one background update check on each application-process launch, including
  login launches, when the user has enabled automatic checks. A recent check
  from a different process no longer suppresses this first check.
- Check every 30 minutes while active. Wake and foreground events only fill in
  overdue checks; a busy updater retries when available without interrupting
  its current session or launching concurrent checks.
- Automatic-check opt-out, interactive update controls, and package
  authentication behavior are unchanged.

Direct-download applications need to adopt this version in a newly built app.
Mac App Store applications are unaffected. This version does not turn on any
alternate release origin.
