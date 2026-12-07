"""Publish the verified app and its update manifest together."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import time
from uuid import uuid4


REPO = "Sigurd-git/oil-Spotlight"
RELEASES = f"repos/{REPO}/releases"
METADATA = "oil-spotlight-update.json"
TAG = re.compile(r"spotlight-v((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))")


def gh(*args, content=None):
    return subprocess.run(["gh", *args], input=content, check=True, stdout=subprocess.PIPE).stdout


def release_command(*args, content=None):
    return gh("release", *args, "--repo", REPO, content=content)


def digest(path):
    with path.open("rb") as source:
        return "sha256:" + hashlib.file_digest(source, "sha256").hexdigest()


def check_assets(release, expected):
    for name, (size, checksum) in expected.items():
        matches = [asset for asset in release["assets"] if asset["name"] == name]
        if len(matches) != 1 or any(
            asset["state"] != "uploaded" or asset["size"] != size or asset.get("digest") != checksum
            for asset in matches
        ):
            raise ValueError(f"GitHub has not verified the expected {name} asset.")


def publish(tag, commit, directory):
    match = TAG.fullmatch(tag)
    if match is None:
        raise ValueError("Release tags must use spotlight-vMAJOR.MINOR.PATCH.")
    version = match[1]
    archive = directory / f"oil-spotlight-{version}.zip"
    metadata = directory / METADATA
    manifest = json.loads(metadata.read_bytes())
    archive_digest = digest(archive)
    expected_url = f"https://github.com/{REPO}/releases/download/{tag}/{archive.name}"
    archive_size = archive.stat().st_size
    manifest_size = metadata.stat().st_size
    if (manifest["version"] != version or manifest["url"] != expected_url
            or type(manifest["build"]) is not int or manifest["build"] <= 0
            or not 0 < manifest_size <= 1_048_576 or not archive_size
            or manifest["size"] != archive_size or "sha256:" + manifest["sha256"] != archive_digest):
        raise ValueError("The release tag, manifest and verified archive must agree.")
    expected = {
        archive.name: (archive_size, archive_digest),
        METADATA: (manifest_size, digest(metadata)),
    }
    if json.loads(gh("api", f"repos/{REPO}/commits/{tag}"))["sha"] != commit:
        raise ValueError("The GitHub tag no longer points to the commit that was packaged.")

    pages = json.loads(gh("api", "--paginate", "--slurp", RELEASES))
    releases = [release for page in pages for release in page]
    current = next((release for release in releases if release["tag_name"] == tag), None)
    if current is not None and not current["draft"]:
        check_assets(current, expected)
    else:
        previous = [(TAG.fullmatch(release["tag_name"]), release) for release in releases if not release["draft"]]
        previous = [(tuple(map(int, match[1].split("."))), release) for match, release in previous if match]
        if previous:
            previous_version, last = max(previous, key=lambda entry: entry[0])
            if tuple(map(int, version.split("."))) <= previous_version:
                raise ValueError(f"The version must advance past {last['tag_name']}.")
            if any(asset["name"] == METADATA and asset["state"] == "uploaded" for asset in last["assets"]):
                previous_manifest = json.loads(release_command("download", last["tag_name"], "--pattern", METADATA, "--output", "-"))
                if manifest["build"] <= previous_manifest["build"]:
                    raise ValueError("The bundle build number must increase with each release.")
        if current is None:
            notes = "\n\n".join("\n".join(f"- {line}" for line in manifest["notes"][lang]) for lang in ("zh", "en"))
            release_command("create", tag, "--verify-tag", "--draft", "--title", f"oil-spotlight {version}",
                            "--notes-file", "-", content=notes.encode())
            current = json.loads(release_command("view", tag, "--json", "apiUrl,isDraft"))
            if not current["isDraft"]:
                raise ValueError("Expected a draft release.")
            release_id = int(current["apiUrl"].rsplit("/", 1)[-1])
        else:
            release_id = current["id"]
        release_command("upload", tag, str(archive), str(metadata), "--clobber")
        staged = json.loads(gh("api", f"{RELEASES}/{release_id}"))
        if not staged["draft"] or staged["prerelease"] or staged["tag_name"] != tag:
            raise ValueError("The verified assets must belong to the matching stable draft.")
        check_assets(staged, expected)
        release_command("edit", tag, "--draft=false", "--latest")

    for delay in (0, 2, 4, 8, 16):
        time.sleep(delay)
        try:
            latest = json.loads(gh("api", "--method", "GET", f"{RELEASES}/latest", "-f", f"check={uuid4().hex}"))
            if latest["tag_name"] == tag and not latest["draft"] and not latest["prerelease"]:
                check_assets(latest, expected)
                print(latest["html_url"])
                return
        except (subprocess.CalledProcessError, ValueError) as error:
            print(f"Waiting for GitHub release metadata: {error}")
    raise ValueError(f"GitHub's latest release endpoint did not confirm {tag}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag")
    parser.add_argument("commit")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        publish(args.tag, args.commit, args.directory)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")
