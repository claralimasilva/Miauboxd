"""Smoke test against public metadata; never use provider or service-role secrets."""
import json
import re
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

source = Path("lib/cloud_backup.dart").read_text()
url = re.search(r"const cloudUrl = '([^']+)';", source).group(1)
key = re.search(r"const cloudKey = '([^']+)';", source).group(1)

cases = [
    ("tmdb", "/3/movie/popular",
     {"language": "pt-BR", "page": "1", "include_adult": "false"}, "results"),
    ("omdb", "/", {"i": "tt0133093"}, "imdbID"),
    ("rawg", "/api/games", {"page": "1", "page_size": "15", "ordering": "-added"}, "results"),
]
failed = False
for provider, path, params, field in cases:
    request = Request(
        url + "/functions/v1/miau-catalog",
        data=json.dumps({"provider": provider, "path": path, "params": params}).encode(),
        headers={"apikey": key, "Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urlopen(request, timeout=45) as response:
            data = json.load(response)
            if not isinstance(data, dict) or not data.get(field):
                raise ValueError("empty or invalid metadata")
            print(f"{provider}: HTTP 200, public metadata received")
    except HTTPError as error:
        # Only log known application codes, never an upstream response or URL.
        code = "unknown"
        try:
            candidate = json.load(error).get("error")
            if candidate in {"sign_in_required", "invalid_session", "project_required",
                             "catalog_unavailable", "catalog_quota", "guest_burst_quota",
                              "guest_daily_quota", "guest_provider_quota", "provider_unavailable",
                             "provider_invalid", "invalid_catalog_request"}:
                code = candidate
        except (ValueError, AttributeError):
            pass
        print(f"{provider}: HTTP {error.code}, {code}")
        failed = True
    except (URLError, TimeoutError, ValueError) as error:
        print(f"{provider}: {type(error).__name__}")
        failed = True

raise SystemExit(1 if failed else 0)
