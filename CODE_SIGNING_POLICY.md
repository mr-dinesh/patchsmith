# Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

This policy describes how PatchSmith releases are signed.

## What is signed

The Windows installer (`PatchSmith-Setup-<version>.exe`) and, where supported, the PowerShell scripts it installs. Only files built from this repository are signed.

## How a release is built and signed

1. A release is built by the [GitHub Actions workflow](.github/workflows/build.yml) from the public source at a version tag. There are no manual builds.
2. The signed result is the exact artifact that workflow produced. Nothing is rebuilt or changed by hand between the build and the signature.
3. Each signing request is approved by the maintainer before the release is published.

## Roles

| Role | Who |
|---|---|
| Author and committer | [mr-dinesh](https://github.com/mr-dinesh) |
| Reviewer | [mr-dinesh](https://github.com/mr-dinesh) |
| Approver of signing requests | [mr-dinesh](https://github.com/mr-dinesh) |

The maintainer uses multi-factor authentication on GitHub and on SignPath.

## Privacy

PatchSmith collects no personal data and sends nothing to the maintainer. See the [privacy statement](https://mrdee.in/privacy/).

## Reporting a problem with a signed file

If you believe a signed PatchSmith file is malicious or was signed in error, open an issue in this repository. The maintainer will respond and, if needed, ask SignPath to revoke the certificate use for that release.
