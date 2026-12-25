# Bugbot rules

Learned rules that apply when a reviewed change is under `app/jobs/`.

## Imports: a finished import is not reported as failed when the completion email cannot be sent

Applies to: `app/jobs/`

`ImportUploadJob` saves the imported entries and deletes the upload, then emails the person. If that completion email raises, treating the error as an import failure sends "import failed" after the journal already changed, and a retry cannot read the deleted upload. Give up only when the import itself fails. Report a completion-email error without the failure email.

# BAD: `deliver_completion_email(result)` inside the same `rescue StandardError` that calls `give_up`
# GOOD: after a successful `import!`, report a mail error to Sentry and do not send the failure email

Production bug, fixed in the review of #538.
