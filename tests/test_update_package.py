import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "update-package.sh"
PROD_URL = "https://puppetdoc.anytype.io/api/v1/prod-any-sync-compatible-versions/"
NIX_UPDATE = ["shell", "--inputs-from", ".", "nixpkgs#nix-update", "--command", "nix-update", "--flake"]
PROD_VERSIONS = {
    "pkg::any-sync-consensusnode": "0.13.4",
    "pkg::any-sync-coordinator": "0.13.5",
    "pkg::any-sync-filenode": "0.13.6",
    "pkg::any-sync-node": "0.13.7",
}
PROD_PACKAGES = {
    "any-sync-consensus": "0.13.4",
    "any-sync-coordinator": "0.13.5",
    "any-sync-filenode": "0.13.6",
    "any-sync-node": "0.13.7",
}


class UpdatePackageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.package = self.root / "pkgs/any-sync/any-sync-node.nix"
        self.package.parent.mkdir(parents=True)
        self.package.write_text('version = "1";\n')
        (self.package.parent / "any-sync-tools.nix").write_text('version = "0.7.0";\n')
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run(["git", "add", "pkgs/any-sync"], cwd=self.root, check=True)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.output = self.root / "output"
        self.env = os.environ | {
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "GITHUB_OUTPUT": str(self.output),
        }

    def run_update(self, nix_body, args=("any-sync-node", "0.13.7")):
        nix = self.bin / "nix"
        nix.write_text('#!/bin/sh\nset -eu\nprintf "%s\\n" "$@" >> nix-args\n' + nix_body + "\n")
        nix.chmod(0o755)
        return subprocess.run(
            ["bash", str(SCRIPT), *args],
            cwd=self.root,
            env=self.env,
            capture_output=True,
            text=True,
        )

    def test_new_version_reports_change(self):
        result = self.run_update('printf \'version = "2";\\n\' > pkgs/any-sync/any-sync-node.nix')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "changed=true\n")
        self.assertEqual(self.package.read_text(), 'version = "2";\n')

    def test_unchanged_package_does_not_request_pull_request(self):
        result = self.run_update(":")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "changed=false\n")

    def test_updater_failure_is_not_reported_as_success(self):
        result = self.run_update('echo "upstream error" >&2; exit 1')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("upstream error", result.stderr)
        self.assertFalse(self.output.exists())

    def test_tools_can_be_updated_manually_to_an_exact_version(self):
        result = self.run_update(":", ("any-sync-tools", "0.7.0"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            (self.root / "nix-args").read_text().splitlines(),
            NIX_UPDATE + ["--version=0.7.0", "any-sync-tools"],
        )

    def test_only_tools_can_auto_discover_a_version(self):
        result = self.run_update('''
shift 7
[ "$#" -eq 1 ] && [ "$1" = any-sync-tools ] || exit 1
printf 'version = "0.8.0";\\n' > pkgs/any-sync/any-sync-tools.nix
''', ("any-sync-tools",))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / "nix-args").read_text().splitlines(), NIX_UPDATE + ["any-sync-tools"])
        self.assertEqual(self.output.read_text(), "changed=true\n")

    def test_missing_or_invalid_version_does_not_invoke_nix(self):
        cases = [(name,) for name in PROD_PACKAGES] + [
            ("any-sync-tools", *args)
            for args in [("",), ("latest",), ("v0.7.0",), ("0.7.0-rc.1",), ("0.7.0\n",), ("0.7.0", "extra")]
        ]
        for args in cases:
            with self.subTest(args=args):
                result = self.run_update(":", args)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("version", result.stderr)
                self.assertFalse((self.root / "nix-args").exists())
                self.assertFalse(self.output.exists())

    def test_unexpected_package_is_rejected(self):
        result = self.run_update(":", ("../../other", "0.13.7"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unsupported package", result.stderr)
        self.assertFalse((self.root / "nix-args").exists())
        self.assertFalse(self.output.exists())


class GroupedUpdateTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.package_dir = self.root / "pkgs/any-sync"
        self.package_dir.mkdir(parents=True)
        for name, version in (PROD_PACKAGES | {"any-sync-tools": "0.7.0"}).items():
            self.write_pin(name, version)
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        curl = bin_dir / "curl"
        curl.write_text('''#!/bin/sh
set -eu
printf '%s\\n' "$@" >> curl-args
if [ "${FAIL_CURL:-}" = true ]; then echo "curl: timed out" >&2; exit 28; fi
printf '%s' "$PROD_RESPONSE"
''')
        curl.chmod(0o755)
        nix = bin_dir / "nix"
        nix.write_text('''#!/bin/sh
set -eu
printf '%s\\n' "$@" >> nix-args
shift 7
if [ "$#" -eq 1 ] && [ "$1" = any-sync-tools ]; then
  package=$1
  version=$TOOLS_TAG_VERSION
elif [ "$#" -eq 2 ] && [ "${1#--version=}" != "$1" ] && [ "$2" != any-sync-tools ]; then
  package=$2
  version=${1#--version=}
else
  echo "expected an exact server version or tools tag discovery" >&2
  exit 1
fi
if [ "$package" = "${FAIL_PACKAGE:-}" ]; then
  echo "update failed for $package" >&2
  exit 1
fi
printf 'version = "%s";\\n' "$version" > "pkgs/any-sync/$package.nix"
''')
        nix.chmod(0o755)
        self.output = self.root / "output"
        self.env = os.environ | {
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "GITHUB_OUTPUT": str(self.output),
            "GIT_AUTHOR_NAME": "Test Maintainer",
            "GIT_AUTHOR_EMAIL": "maintainer@example.invalid",
            "GIT_COMMITTER_NAME": "Test Maintainer",
            "GIT_COMMITTER_EMAIL": "maintainer@example.invalid",
            "TOOLS_TAG_VERSION": "0.7.0",
            "PROD_RESPONSE": json.dumps({
                "10": PROD_VERSIONS | {"pkg::any-sync-filenode2": "not a version"},
                "2": dict.fromkeys(PROD_VERSIONS, "9.9.9"),
                "1": None,
            }),
        }
        self.git("init", "-q", "-b", "main")
        self.git("add", "pkgs/any-sync")
        self.git("commit", "-qm", "Main already matches prod")

    def git(self, *args):
        return subprocess.run(
            ["git", *args], cwd=self.root, env=self.env, check=True,
            capture_output=True, text=True,
        ).stdout.strip()

    def write_pin(self, name, version):
        (self.package_dir / f"{name}.nix").write_text(f'version = "{version}";\n')

    def run_update(self):
        return subprocess.run(
            ["bash", str(SCRIPT.parent / "update-packages.sh")],
            cwd=self.root, env=self.env, capture_output=True, text=True,
        )

    def assert_update_calls(self, *, discover_tools=True):
        expected = [arg for name, version in PROD_PACKAGES.items()
                    for arg in NIX_UPDATE + [f"--version={version}", name]]
        if discover_tools:
            expected += NIX_UPDATE + ["any-sync-tools"]
        self.assertEqual((self.root / "nix-args").read_text().splitlines(), expected)

    def test_newest_numeric_record_is_fetched_once_and_updated_as_one_group(self):
        self.write_pin("any-sync-consensus", "0.13.3")
        self.write_pin("any-sync-node", "0.13.6")
        self.git("add", "pkgs/any-sync")
        self.env["TOOLS_TAG_VERSION"] = "0.8.0"
        result = self.run_update()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            (self.root / "curl-args").read_text().splitlines(),
            ["--disable", "--fail", "--silent", "--show-error", "--connect-timeout", "10", "--max-time", "30", PROD_URL],
        )
        self.assert_update_calls()
        self.assertEqual(self.output.read_text(), "changed=true\n")
        self.assertEqual(self.git("diff", "--name-only").splitlines(), [
            "pkgs/any-sync/any-sync-consensus.nix", "pkgs/any-sync/any-sync-node.nix",
            "pkgs/any-sync/any-sync-tools.nix",
        ])

    def test_tools_only_change_requests_pull_request(self):
        self.env["TOOLS_TAG_VERSION"] = "0.8.0"
        result = self.run_update()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "changed=true\n")
        self.assertEqual(self.git("diff", "--name-only"), "pkgs/any-sync/any-sync-tools.nix")
        self.assertEqual((self.package_dir / "any-sync-tools.nix").read_text(), 'version = "0.8.0";\n')
        self.assert_update_calls()

    def test_unchanged_stack_does_not_request_pull_request(self):
        result = self.run_update()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "changed=false\n")
        self.assert_update_calls()

    def test_reconciles_stale_pr_branch_even_when_main_already_matches_prod(self):
        branch = "automation/update-any-sync-stack-84-1"
        self.git("switch", "-qc", branch)
        self.write_pin("any-sync-node", "0.14.0")
        self.write_pin("any-sync-tools", "0.8.0")
        self.git("commit", "-qam", "Old pre-prod targets")
        self.env["TOOLS_TAG_VERSION"] = "0.9.0"
        before = self.git("rev-parse", "HEAD")
        result = self.run_update()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "changed=true\n")
        self.assertEqual(self.git("diff", "--name-only").splitlines(), [
            "pkgs/any-sync/any-sync-node.nix", "pkgs/any-sync/any-sync-tools.nix",
        ])
        self.assertEqual((self.package_dir / "any-sync-node.nix").read_text(), 'version = "0.13.7";\n')
        self.assertEqual((self.package_dir / "any-sync-tools.nix").read_text(), 'version = "0.9.0";\n')
        self.assertEqual(self.git("branch", "--show-current"), branch)
        self.assertEqual(self.git("rev-parse", "HEAD"), before)

    def assert_failed_before_nix(self, result, diagnostic):
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(diagnostic, result.stderr)
        self.assertFalse((self.root / "nix-args").exists())
        self.assertFalse(self.output.exists())

    def test_fetch_failure_does_not_update_packages(self):
        self.env["FAIL_CURL"] = "true"
        self.assert_failed_before_nix(self.run_update(), "timed out")

    def test_rejects_bad_json_or_top_level_shape(self):
        for response in ("", "{", "{}", "null", "[]", '{"latest":{}}', "{} {}"):
            with self.subTest(response=response):
                self.env["PROD_RESPONSE"] = response
                self.assert_failed_before_nix(self.run_update(), "prod compatibility")

    def test_rejects_ambiguous_newest_timestamp(self):
        self.env["PROD_RESPONSE"] = json.dumps({"010": PROD_VERSIONS, "10": PROD_VERSIONS})
        self.assert_failed_before_nix(self.run_update(), "ambiguous newest timestamp")

    def test_rejects_invalid_newest_record_instead_of_falling_back(self):
        for record in (None, [], {}):
            with self.subTest(record=record):
                self.env["PROD_RESPONSE"] = json.dumps({"2": PROD_VERSIONS, "10": record})
                self.assert_failed_before_nix(self.run_update(), "prod compatibility")

    def test_rejects_missing_or_invalid_required_version_before_any_update(self):
        key = "pkg::any-sync-node"
        incomplete = {name: version for name, version in PROD_VERSIONS.items() if name != key}
        records = [incomplete] + [
            PROD_VERSIONS | {key: invalid}
            for invalid in (None, 123, [], "", "latest", "v1.2.3", "1.2", "1.2.3-rc.1", "1.2.3\n")
        ]
        for record in records:
            with self.subTest(record=record):
                self.env["PROD_RESPONSE"] = json.dumps({"2": PROD_VERSIONS, "10": record})
                self.assert_failed_before_nix(self.run_update(), key)

    def test_failure_after_an_update_does_not_report_partial_success(self):
        for package in ("any-sync-node", "any-sync-tools"):
            with self.subTest(package=package):
                (self.root / "nix-args").unlink(missing_ok=True)
                self.write_pin("any-sync-consensus", "0.13.3")
                self.git("add", "pkgs/any-sync/any-sync-consensus.nix")
                self.env["FAIL_PACKAGE"] = package
                result = self.run_update()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"update failed for {package}", result.stderr)
                self.assertFalse(self.output.exists())
                self.assert_update_calls(discover_tools=(package == "any-sync-tools"))
                self.assertEqual(self.git("diff", "--name-only"), "pkgs/any-sync/any-sync-consensus.nix")


class FindUpdateBranchTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        gh = bin_dir / "gh"
        gh.write_text('''#!/bin/sh
set -eu
[ "$1" = pr ] && [ "$2" = list ]
if [ "${FAIL_GH:-}" = true ]; then echo "API failed" >&2; exit 1; fi
printf '%s' "${BRANCHES:-}"
''')
        gh.chmod(0o755)
        self.output = self.root / "output"
        self.github_env = self.root / "github-env"
        self.env = os.environ | {
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "GITHUB_REPOSITORY": "test/repo",
            "BASE_BRANCH": "main",
            "GITHUB_RUN_ID": "123",
            "GITHUB_RUN_ATTEMPT": "2",
            "GITHUB_OUTPUT": str(self.output),
            "GITHUB_ENV": str(self.github_env),
        }

    def find(self):
        return subprocess.run(
            ["bash", str(SCRIPT.parent / "find-update-branch.sh")],
            cwd=self.root, env=self.env, capture_output=True, text=True,
        )

    def test_new_update_uses_unique_branch(self):
        result = self.find()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "open=false\n")
        self.assertEqual(self.github_env.read_text(), "UPDATE_BRANCH=automation/update-any-sync-stack-123-2\n")

    def test_existing_pr_reuses_its_branch(self):
        self.env["BRANCHES"] = "automation/update-any-sync-stack-50-1\n"
        result = self.find()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(), "open=true\n")
        self.assertEqual(self.github_env.read_text(), "UPDATE_BRANCH=automation/update-any-sync-stack-50-1\n")

    def test_multiple_prs_fail_instead_of_selecting_one(self):
        self.env["BRANCHES"] = "automation/update-any-sync-stack-50-1\nautomation/update-any-sync-stack-51-1\n"
        result = self.find()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Multiple open", result.stderr)
        self.assertFalse(self.output.exists())

    def test_invalid_branch_is_rejected(self):
        self.env["BRANCHES"] = "automation/update-any-sync-stack-not-a-run\n"
        result = self.find()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Invalid stack update branch", result.stderr)
        self.assertFalse(self.output.exists())

    def test_api_failure_does_not_act_as_no_pr(self):
        self.env["FAIL_GH"] = "true"
        result = self.find()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("API failed", result.stderr)
        self.assertFalse(self.output.exists())


class PrepareUpdateBranchTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.remote = self.root / "remote.git"
        self.source = self.root / "source"
        self.runner = self.root / "runner"
        self.branch = "automation/update-any-sync-stack"
        self.env = os.environ | {
            "GIT_AUTHOR_NAME": "Test Maintainer",
            "GIT_AUTHOR_EMAIL": "maintainer@example.invalid",
            "GIT_COMMITTER_NAME": "Test Maintainer",
            "GIT_COMMITTER_EMAIL": "maintainer@example.invalid",
        }
        self.git(self.root, "init", "--bare", "-q", str(self.remote))
        self.git(self.root, "init", "-q", "-b", "main", str(self.source))
        (self.source / "package.nix").write_text("base\n")
        self.git(self.source, "add", "package.nix")
        self.git(self.source, "commit", "-qm", "base")
        self.git(self.source, "remote", "add", "origin", str(self.remote))
        self.git(self.source, "push", "-q", "origin", "main")
        self.git(self.root, "--git-dir", str(self.remote), "symbolic-ref", "HEAD", "refs/heads/main")

    def git(self, cwd, *args):
        return subprocess.run(
            ["git", *args], cwd=cwd, env=self.env, check=True,
            capture_output=True, text=True,
        ).stdout.strip()

    def create_remote_branch(self):
        self.git(self.source, "switch", "-qc", self.branch)
        (self.source / "package.nix").write_text("manual fix\n")
        self.git(self.source, "add", "package.nix")
        self.git(self.source, "commit", "-qm", "manual fix")
        commit = self.git(self.source, "rev-parse", "HEAD")
        self.git(self.source, "push", "-q", "origin", self.branch)
        self.git(self.source, "switch", "-q", "main")
        return commit

    def clone(self):
        self.git(self.root, "clone", "-q", str(self.remote), str(self.runner))

    def prepare(self, pr_open):
        return subprocess.run(
            ["bash", str(SCRIPT.parent / "prepare-update-branch.sh"), "main", self.branch, pr_open],
            cwd=self.runner, env=self.env, capture_output=True, text=True,
        )

    def test_new_branch_starts_at_main(self):
        self.clone()
        result = self.prepare("false")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git(self.runner, "branch", "--show-current"), self.branch)
        self.assertEqual(self.git(self.runner, "rev-parse", "HEAD"), self.git(self.runner, "rev-parse", "origin/main"))

    def test_existing_pr_preserves_manual_commit_and_merges_main(self):
        manual_commit = self.create_remote_branch()
        (self.source / "other.nix").write_text("main change\n")
        self.git(self.source, "add", "other.nix")
        self.git(self.source, "commit", "-qm", "main change")
        self.git(self.source, "push", "-q", "origin", "main")
        self.clone()
        result = self.prepare("true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.runner / "package.nix").read_text(), "manual fix\n")
        self.assertEqual((self.runner / "other.nix").read_text(), "main change\n")
        self.git(self.runner, "merge-base", "--is-ancestor", manual_commit, "HEAD")
        self.git(self.runner, "merge-base", "--is-ancestor", "origin/main", "HEAD")

    def test_existing_branch_without_open_pr_is_not_replaced(self):
        commit = self.create_remote_branch()
        self.clone()
        result = self.prepare("false")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("already exists", result.stderr)
        self.assertEqual(self.git(self.runner, "rev-parse", f"origin/{self.branch}"), commit)

    def test_conflicting_main_does_not_update_remote_branch(self):
        commit = self.create_remote_branch()
        (self.source / "package.nix").write_text("conflicting main change\n")
        self.git(self.source, "add", "package.nix")
        self.git(self.source, "commit", "-qm", "conflicting main change")
        self.git(self.source, "push", "-q", "origin", "main")
        self.clone()
        result = self.prepare("true")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git(self.runner, "rev-parse", f"origin/{self.branch}"), commit)

    def push_update(self):
        env = self.env | {
            "UPDATE_BRANCH": self.branch,
            "BASE_BRANCH": "main",
            "PR_OPEN": "true",
            "GITHUB_REPOSITORY": "test/repo",
        }
        return subprocess.run(
            ["bash", str(SCRIPT.parent / "push-update-branch.sh")],
            cwd=self.runner, env=env, capture_output=True, text=True,
        )

    def test_push_appends_to_existing_manual_commit(self):
        manual_commit = self.create_remote_branch()
        self.clone()
        self.assertEqual(self.prepare("true").returncode, 0)
        (self.runner / "new.nix").write_text("new update\n")
        self.git(self.runner, "add", "new.nix")
        self.git(self.runner, "commit", "-qm", "new update")
        result = self.push_update()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.git(self.runner, "merge-base", "--is-ancestor", manual_commit, "HEAD")
        self.assertEqual(self.git(self.root, "--git-dir", str(self.remote), "rev-parse", self.branch), self.git(self.runner, "rev-parse", "HEAD"))

    def test_concurrent_push_is_rejected_without_losing_manual_commit(self):
        self.create_remote_branch()
        self.clone()
        self.assertEqual(self.prepare("true").returncode, 0)
        self.git(self.source, "switch", "-q", self.branch)
        (self.source / "manual.nix").write_text("concurrent fix\n")
        self.git(self.source, "add", "manual.nix")
        self.git(self.source, "commit", "-qm", "concurrent fix")
        self.git(self.source, "push", "-q", "origin", self.branch)
        concurrent_commit = self.git(self.source, "rev-parse", "HEAD")
        (self.runner / "new.nix").write_text("new update\n")
        self.git(self.runner, "add", "new.nix")
        self.git(self.runner, "commit", "-qm", "new update")
        result = self.push_update()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git(self.root, "--git-dir", str(self.remote), "rev-parse", self.branch), concurrent_commit)

    def test_new_branch_is_pushed_before_creating_pr(self):
        self.clone()
        self.assertEqual(self.prepare("false").returncode, 0)
        (self.runner / "new.nix").write_text("new update\n")
        self.git(self.runner, "add", "new.nix")
        self.git(self.runner, "commit", "-qm", "new update")
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        gh = bin_dir / "gh"
        gh.write_text('#!/bin/sh\ngit --git-dir "$REMOTE" show-ref --verify --quiet "refs/heads/$UPDATE_BRANCH" || exit 1\nprintf "%s\\n" "$@" > "$GH_CALL"\n')
        gh.chmod(0o755)
        call = self.root / "gh-call"
        env = self.env | {
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "UPDATE_BRANCH": self.branch,
            "BASE_BRANCH": "main",
            "PR_OPEN": "false",
            "GITHUB_REPOSITORY": "test/repo",
            "GH_CALL": str(call),
            "REMOTE": str(self.remote),
        }
        result = subprocess.run(
            ["bash", str(SCRIPT.parent / "push-update-branch.sh")],
            cwd=self.runner, env=env, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git(self.root, "--git-dir", str(self.remote), "rev-parse", self.branch), self.git(self.runner, "rev-parse", "HEAD"))
        args = call.read_text().splitlines()
        self.assertEqual(args[:2], ["pr", "create"])
        self.assertIn(self.branch, args)
        self.assertIn("main", args)


if __name__ == "__main__":
    unittest.main()
