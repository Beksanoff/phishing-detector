# Security policy

## Report a security problem

Please keep the details out of public issues, pull requests and CI logs.
On this repository's page, open **Security and quality** and choose
**Report a vulnerability** if the button is available.

If the button is missing, open an issue with just this question and wait for
a maintainer to provide a private contact.

> How can I send a security report privately?

## What to send privately

- The affected component and the commit or release you used.
- What happened, what you expected and who could be affected.
- Steps to reproduce on a local test stack, if available. Use a synthetic email
  and test accounts. For a dependency alert, include the package, version and advisory ID.

Leave out real emails, personal data, passwords, cookies, tokens and AWS credentials.
Check screenshots and log excerpts for these too. Never attach a `.env` file.
If a credential was exposed, ask its owner to revoke or rotate it promptly.

## Dependency alerts

If Dependabot alerts are enabled, maintainers can review them under
**Security and quality**.
Check which component uses the affected version and whether it ships with the
application or runs only during builds or tests. If the alert needs no change,
record the reason in the alert.

Choose a release at least 7 days old. Follow [Updating the dependency locks](README.md#updating-the-dependency-locks)
to regenerate lockfiles. Do not edit them by hand. After updating a dependency
or an image pin, run the [project's CI checks](README.md#ci).
