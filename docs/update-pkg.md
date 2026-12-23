# Any-Sync package maintenance

The `Update Any-Sync packages` workflow runs daily and can also be started with
`workflow_dispatch`. Each run fetches [Anytype's prod compatibility feed](https://puppetdoc.anytype.io/api/v1/prod-any-sync-compatible-versions/)
once and uses its newest numeric timestamp. The consensus, coordinator,
filenode and node versions must all be exact `X.Y.Z` strings before any package
is updated. For servers there is no fallback to older records, stage1 or tags.
`nix-update` from the flake's pinned nixpkgs applies the four exact versions,
then discovers the `any-sync-tools` tag as before, without `--version`. The
tools package is not in the prod feed, so the selected tag does not imply
compatibility with the server versions.

If all updates succeed, changes to any of the five packages are proposed in
one stack PR; no changes create no PR. A fetch, validation or package update
failure stops the job without pushing a partial batch.

An existing stack PR is refreshed by merging the default branch and appending
new commits; it is never force-pushed. The updater reconciles the four server
pins and updates tools on that branch even when the default branch already
matches prod. It does not undo unrelated PR changes. Merge conflicts or
concurrent pushes fail the job for manual investigation. The GitHub App token
makes the existing PR evaluation and NixOS VM checks run without manual
workflow approval. Review PRs manually and merge only after the full NixOS VM
check passes.

After the prod workflow migration lands and before the next updater run, the
operator must retire pre-prod PR #84 after preserving any manual work worth
carrying forward. Do not merge the stale PR or reset or force-push its branch;
the workflow does not close it automatically.

A failed update job leaves the fetch or validation error, or the failing
package and its error, in the Actions run. A failure after the PR is opened
appears in that PR's checks. The project skill
`/skill:investigating-package-updates` guides Pi through either failure. Hermes
polling and automatic agent invocation are not part of this workflow.

## Update manually

Run from the repository root with the package name and intended exact `X.Y.Z`
version. The helper passes `--version=VERSION` to `nix-update`. Only
`any-sync-tools` may omit the version to use automatic tag discovery.

```sh
GITHUB_OUTPUT=/dev/null bash scripts/update-package.sh any-sync-node 0.13.6
nix build --print-build-logs .#any-sync-node
nix flake check --no-build --all-systems --show-trace
```

On an x86_64 Linux host with KVM, also run the stack integration test:

```sh
nix build --show-trace --print-build-logs .#checks.x86_64-linux.any-sync-test
```

Review the full NixOS VM result before merging, not just package builds or
flake evaluation. If the VM check fails, inspect its logs and retry the full
check after resolving the failure (or if it was transient). Do not bypass it.
Inspect the diff and upstream release notes, including compatibility and local
patches. Some package expressions disable upstream tests; a successful build is
not evidence that those tests ran. Do not change `flake.lock` as part of a
package-only update.
