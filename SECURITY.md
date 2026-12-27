# Security policy

## Report a security problem

Please keep the details out of public issues, pull requests and CI logs.
Open the [security advisories for the main repository](https://github.com/Maximal1337/phishing-detector/security/advisories)
and choose **Report a vulnerability** if the button is available.

If the button is missing, [open an issue](https://github.com/Maximal1337/phishing-detector/issues/new)
with just this question and wait for a maintainer to provide a private contact.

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

Maintainers can review [Dependabot alerts](https://github.com/Maximal1337/phishing-detector/security/dependabot)
when enabled. Check which component uses the affected version and whether it
ships with the application or runs only during builds or tests. For a fix,
update the relevant lockfile or image pin and run the [project's CI checks](README.md#ci).
If the alert needs no change, record the reason in the alert.
