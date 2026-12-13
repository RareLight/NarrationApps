# CI readiness and external activation

The candidate is GitHub Actions on a dedicated **self-hosted macOS arm64** runner
with the verified Xcode 27.1/macOS 27 SDK composition. Review runner compatibility
and the chosen actions against the provider documentation before activation:
[runner images](https://github.com/actions/runner-images),
[self-hosted runners](https://docs.github.com/en/actions/hosting-your-own-runners),
[workflow syntax](https://docs.github.com/en/actions/writing-workflows/workflow-syntax-for-github-actions).
This documentation review does not perform that provider/security review or
activate remote execution.

The repository provides local gate selection through `scripts/ci.sh`.
Remote CI remains inactive.

## Activation requires the operator

1. Confirm the intended source commit is available in the configured monorepo
   origin. Initial source publication is complete; CI remains inactive.
2. Review official provider/runner and action documentation. Authorize any cost.
   Register a dedicated, access-controlled arm64 runner with
   `narration-xcode-27-1`; do not use the production app user or private libraries.
3. Provide least-privilege access to the single source repository. Both apps are
   included in that checkout. No credentials enter a URL or repository.
4. Use fresh disposable job workspaces; setup only prepares pinned dependencies.
   Configure ephemeral runner cleanup outside this workflow. Never copy DerivedData
   or SwiftPM workspace state into another checkout.
5. After review, configure a workflow under `.github/workflows/` to call
   `scripts/ci.sh` on trusted main pushes and manual dispatch. Untrusted PR code
   must never execute on this runner.
6. Run manual full then release. Inspect ignored `summary.json` and logs on the
   runner; add an authorized artifact-retention policy before relying on remote
   evidence. A remote CI pass requires a successful run of the selected gates.

## Gate policy

`scripts/ci.sh` delegates to the standard development gates. Ordinary docs and
configuration changes select quick. Source, fixture and check-script changes select
full. Shared public/presentation sources, manifests/pins, patches/notices, workspace,
worker/project/build tooling or composition changes select full plus
release. A missing/unknown comparison revision conservatively selects release.
Manual quick/full/release dispatch is explicit. Full/release use locked prepared
sources without automatic updates. Full's preparation is network-denied; native
workers/probes are individually network-denied, separate from setup acquisition.

No cache is shared across jobs/checkouts. Future cache proposals must key Xcode
build, SDK, architecture, absolute checkout path, all lockfiles and patch hashes.
The local CI gates run without the GUI, model downloads or native inference.
Native gates require a separately
authorized compatible model-equipped machine, idle apps and serialized GPU work;
use the documented native tier locally rather than pretending hosted CI ran it.
Safari, Keychain, WebDAV, private documents, signing accounts and live feeds remain
operator-owned. Provider activation and real remote results are **pending**.
