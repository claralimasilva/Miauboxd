"""Report resolved Pub dependencies, license files and known OSV advisories.

Network failures are explicitly incomplete, not a clean audit. No project
source, credentials, package paths or license contents are sent to OSV.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import sys
from urllib.parse import urljoin, urlparse, unquote
from urllib.request import Request, urlopen

OSV = "https://api.osv.dev/v1/querybatch"


def package_roots(config_path):
    config = json.loads(config_path.read_text(encoding="utf-8"))
    roots = {}
    for package in config["packages"]:
        uri = urlparse(urljoin(config_path.resolve().as_uri(), package["rootUri"]))
        if uri.scheme == "file":
            roots[package["name"]] = Path(unquote(uri.path))
    return roots


def license_inventory(root):
    if root is None or not root.is_dir():
        return []
    result = []
    for path in sorted(root.iterdir()):
        if path.is_file() and path.name.upper().startswith(
            ("LICENSE", "LICENCE", "COPYING", "NOTICE")
        ):
            if path.stat().st_size > 2 * 1024 * 1024:
                continue
            data = path.read_bytes()
            result.append({
                "file": path.name,
                "sha256": hashlib.sha256(data).hexdigest(),
                "text": data.decode("utf-8", errors="replace"),
            })
    return result


def query_osv(queries):
    request = Request(
        OSV,
        data=json.dumps({"queries": queries}).encode(),
        headers={"Content-Type": "application/json", "User-Agent": "Miauboxd-CI"},
        method="POST",
    )
    with urlopen(request, timeout=25) as response:
        raw = response.read(4 * 1024 * 1024 + 1)
    if len(raw) > 4 * 1024 * 1024:
        raise ValueError("OSV response too large")
    results = json.loads(raw)["results"]
    if not isinstance(results, list) or len(results) != len(queries):
        raise ValueError("OSV response does not match queries")
    for row in results:
        if not isinstance(row, dict) or row.get("next_page_token"):
            raise ValueError("OSV response incomplete")
        vulns = row.get("vulns", [])
        if not isinstance(vulns, list) or any(
            not isinstance(v, dict) or not isinstance(v.get("id"), str)
            for v in vulns
        ):
            raise ValueError("Invalid OSV vulnerability entry")
    return results


def audit(deps, roots, lookup=query_osv):
    packages = sorted(
        (p for p in deps["packages"] if p["source"] != "root"),
        key=lambda p: p["name"],
    )
    rows = []
    for p in packages:
        rows.append({
            "name": p["name"],
            "version": p["version"],
            "kind": p["kind"],
            "source": p["source"],
            "licenses": license_inventory(roots.get(p["name"])),
            "advisory_status": "not_scanned" if p["source"] == "hosted" else "out_of_scope",
            "advisories": [],
        })
    hosted = [row for row in rows if row["source"] == "hosted"]
    for offset in range(0, len(hosted), 50):
        batch = hosted[offset:offset + 50]
        queries = [
            {"package": {"name": p["name"], "ecosystem": "Pub"}, "version": p["version"]}
            for p in batch
        ]
        try:
            results = lookup(queries)
            if len(results) != len(batch):
                raise ValueError("Incomplete response")
            for row, result in zip(batch, results):
                row["advisories"] = sorted({v["id"] for v in result.get("vulns", [])})
                row["advisory_status"] = "known_advisory" if row["advisories"] else "no_known_advisory"
        except (OSError, ValueError, KeyError, TypeError):
            for row in batch:
                row["advisory_status"] = "unavailable"
                row["advisories"] = []
    return {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "resolved_packages": len(rows),
        "hosted_packages": len(hosted),
        "scan_complete": bool(hosted) and all(
            r["advisory_status"] in ("known_advisory", "no_known_advisory")
            for r in hosted
        ),
        "packages": rows,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dependencies", type=Path, required=True)
    parser.add_argument("--config", type=Path, default=Path(".dart_tool/package_config.json"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    report = audit(
        json.loads(args.dependencies.read_text(encoding="utf-8")),
        package_roots(args.config),
    )
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    rows = report["packages"]
    flagged = [p for p in rows if p["advisories"]]
    missing = [p for p in rows if not p["licenses"]]
    print(f"Resolved: {len(rows)}; hosted: {report['hosted_packages']}; "
          f"known advisory packages: {len(flagged)}; missing license files: {len(missing)}")
    if not report["scan_complete"]:
        print("::warning::OSV scan incomplete; review artifact and retry.")
    for row in flagged:
        print(f"::warning::Known advisories in {row['name']} {row['version']}: "
              + ", ".join(row["advisories"]))
    for row in missing:
        print(f"::notice::Review license files for {row['name']} {row['version']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
