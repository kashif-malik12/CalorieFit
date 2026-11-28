import json
import os
from pathlib import Path

from google.oauth2 import service_account
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError

PACKAGE_NAME = "com.caloriefit.app"
SCOPE = "https://www.googleapis.com/auth/androidpublisher"


def main():
    secret = os.environ.get("PLAY_STORE_JSON_KEY")
    if not secret:
        raise RuntimeError("PLAY_STORE_JSON_KEY is missing or unavailable to this workflow.")
    copy = json.loads(Path("marketing/play-listing.json").read_text(encoding="utf-8"))
    credentials = service_account.Credentials.from_service_account_info(
        json.loads(secret), scopes=[SCOPE])
    edits = build("androidpublisher", "v3", credentials=credentials, cache_discovery=False).edits()
    edit_id = edits.insert(packageName=PACKAGE_NAME, body={}).execute()["id"]
    params = {"packageName": PACKAGE_NAME, "editId": edit_id}
    committed = False
    try:
        track = edits.tracks().get(**params, track="production").execute()
        completed = [
            int(code) for release in track.get("releases", [])
            if release.get("status") == "completed"
            for code in release.get("versionCodes", [])
        ]
        if not completed:
            raise RuntimeError("No completed production release was visible.")
        version = min(completed)
        print(f"Lowest visible completed production version code: {version}")
        changed = []
        for listing in edits.listings().list(**params).execute().get("listings", []):
            language = listing["language"]
            localized = copy.get(language.split("-")[0])
            if localized is None:
                continue
            fields = {
                "shortDescription": localized["short"],
                "fullDescription": localized["base"] + (
                    "\n\n" + localized["since_18"] if version >= 18 else ""),
            }
            if len(fields["shortDescription"]) > 80 or len(fields["fullDescription"]) > 4000:
                raise ValueError(f"Listing text exceeds Google Play limits for {language}")
            if all(listing.get(key) == value for key, value in fields.items()):
                continue
            edits.listings().patch(**params, language=language, body=fields).execute()
            changed.append(language)
        if changed:
            edits.validate(**params).execute()
            edits.commit(**params).execute()
            committed = True
            print("Submitted listing text for: " + ", ".join(changed))
        else:
            print("No existing English or French description required a change.")
    finally:
        if not committed:
            try:
                edits.delete(**params).execute()
            except HttpError:
                print("Could not discard the temporary Play edit.")


if __name__ == "__main__":
    try:
        main()
    except HttpError as error:
        payload = json.loads(error.content).get("error", {})
        reasons = sorted({entry.get("reason", "unspecified") for entry in payload.get("errors", [])})
        print(f"::error::Google Play API HTTP {error.resp.status}: {payload.get('status', 'unknown')}, {', '.join(reasons)}")
        raise SystemExit(1)
    except RuntimeError as error:
        print(f"::error::{error}")
        raise SystemExit(1)
    except ValueError:
        print("::error::Could not parse the Play service-account credential or listing configuration.")
        raise SystemExit(1)
