# Security Policy

## Reporting a vulnerability

**Please don't open a public issue for security problems.**

Report it privately through GitHub instead: go to the **Security** tab of this repository and click **Report a vulnerability**. Only the maintainer can see the report.

Please include:
- what you found and where (file and line if you can)
- steps to reproduce
- what impact you think it has

I'll acknowledge the report as soon as I can and keep you updated while it's fixed. Please give me a reasonable amount of time to release a fix before you disclose it publicly.

## What counts as a security issue here

- Anything that stores, logs or prints passwords, tokens or secrets
- A path where a session connects to the **wrong tenant** without failing verification
- A session that survives past its expiry, or a second tenant that stays connected after switching
- Real tenant data getting into the repository (the example config must stay fictional)

## Safe use

- Sign-in is interactive MFA through each Microsoft module's own token cache. This module **never stores credentials**.
- Your real config lives at `~/.m365-tenant-switcher/tenants.json`, outside the repo, and `tenants.json` is gitignored. Keep it that way.
- Fill in each tenant's `tenantId` for exact-ID verification.
- Use least-privilege admin roles and Conditional Access on the accounts you sign in with. This tool doesn't replace them.

## Supported versions

Only the latest version on the `main` branch gets security fixes.
