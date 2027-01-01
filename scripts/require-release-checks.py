"""Run only on dev pushes. Cancelled, skipped, partial or stale checks never qualify."""
import json
import os
import subprocess
import time


def api(path):
    repo = os.environ["GITHUB_REPOSITORY"]
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/{path}"]))


def ready(workflow, names, sha):
    query = f"actions/workflows/{workflow}/runs?head_sha={sha}&branch=dev&event=push&per_page=10"
    runs = [r for r in api(query)["workflow_runs"] if r["head_sha"] == sha and r["head_branch"] == "dev"]
    if not runs:
        return False
    run = max(runs, key=lambda x: x["id"])
    if run["status"] != "completed":
        return False
    if run["conclusion"] != "success":
        raise SystemExit(f"{workflow} did not pass: {run['html_url']}")
    jobs = api(f"actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
    passed = {j["name"] for j in jobs if j["conclusion"] == "success" and j["head_sha"] == sha}
    if names - passed:
        raise SystemExit(f"{workflow} missing: {sorted(names - passed)}")
    return True


def main():
    sha = os.environ["GITHUB_SHA"]
    for attempt in range(90):
        if api("branches/dev")["commit"]["sha"] != sha:
            raise SystemExit("dev advanced. Do not overwrite a newer release.")
        docs = ready("documents.yml", {"documents", "output-checks"}, sha)
        ui = ready("dev-ui.yml", {"navigation", "documents", "layout", "imports", "media"}, sha)
        if docs and ui:
            return
        print(f"Waiting for {sha[:8]} validation, minute {attempt + 1}", flush=True)
        time.sleep(60)
    raise SystemExit("Checks unavailable. No release published.")


if __name__ == "__main__":
    main()
