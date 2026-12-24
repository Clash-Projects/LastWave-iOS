"""Lists compiler errors and failed tests in the job summary and as annotations: ci_summary.py <xcresult> <log>"""
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent


def compiler_errors(results):
    """(file, line, message) for every error in the output of `xcresulttool get build-results`."""
    found = []
    for error in results.get("errors", []):
        url = urllib.parse.urlparse(error.get("sourceURL", ""))
        path = urllib.parse.unquote(url.path)
        line = urllib.parse.parse_qs(url.fragment).get("StartingLineNumber")
        # Xcode counts lines from 0 here.
        found.append((path.removeprefix(f"{ROOT}/"), int(line[0]) + 1 if line else None, error["message"]))
    return found


def failed_tests(node, test=""):
    """(file, line, message) for every failure below a node of `xcresulttool get test-results tests`."""
    if node.get("nodeType") == "Test Case":
        test = node["name"]
    if node.get("nodeType") == "Failure Message":
        place = re.match(r"([^\s:/]+\.swift):(\d+): (.*)", node["name"], re.S)
        if not place:
            return [("", None, f"{test}: {node['name']}")]
        path = next(ROOT.glob(f"LastWaveTests/**/{place[1]}"), None)
        file = path.relative_to(ROOT).as_posix() if path else place[1]
        return [(file, int(place[2]), f"{test}: {place[3]}")]
    children = node.get("children", []) + node.get("testNodes", [])
    return [failure for child in children for failure in failed_tests(child, test)]


def read(bundle, *what):
    result = subprocess.run(["xcrun", "xcresulttool", "get", *what, "--path", bundle], capture_output=True, text=True)
    return json.loads(result.stdout) if result.returncode == 0 else {}


def main(bundle, log):
    errors = compiler_errors(read(bundle, "build-results"))
    failures = [] if errors else failed_tests(read(bundle, "test-results", "tests"))
    summary = []
    for title, problems in (("Compiler errors", errors), ("Failed tests", failures)):
        if problems:
            summary += [f"### {title}: {len(problems)}", ""]
        for file, line, message in problems:
            place = f"{file}:{line}" if line else file
            summary.append(f"- `{place or 'no file'}` {' '.join(message.split())}")
            escaped = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            print(f"::error file={file},line={line or 1},title={title}::{escaped}")
    if not summary:
        tail = pathlib.Path(log).read_text(errors="replace").splitlines()[-40:] if os.path.exists(log) else ["No log."]
        summary = ["### Failed without a compiler error or a failed test", "```", *tail, "```"]
    print("\n".join(summary))
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as file:
        file.write("\n".join(summary) + "\n")


if __name__ == "__main__":
    main(*sys.argv[1:])
