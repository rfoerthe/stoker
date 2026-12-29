#!/bin/zsh
# ---------------------------------------------------------------------------
# Stoker: publishes a DMG from target/dist as a release on GitHub.
#
# Lists the DMGs that have a .sha256 file next to them, lets you choose one,
# checks its checksum, signature and notarization, reads the version from the app
# in the DMG, sets the tag v<version> and creates the release with the DMG, the
# .sha256 file and the notes from CHANGELOG.md. The release starts as a draft and
# is published only once GitHub reports the same SHA-256 for every file. This
# also works with immutable releases.
#
# Usage:  ./build.sh --dist  →  ./github-release.sh
#
# Requirements: GitHub CLI (gh), logged in with write access to the repository,
# and a signed and notarized DMG from ./build.sh --dist.
#
# If the tag does not exist yet, HEAD is tagged. The working tree must be clean,
# HEAD must already be pushed, and Info.plist and CHANGELOG.md must have the
# version of the DMG, with a date in the changelog entry.
#
# Options:
#   --dry-run   run all checks and show what would happen
#   --yes       publish without asking
#
# Environment variables:
#   GIT_REMOTE   remote for the tag and release (default: origin)
#   GITHUB_REPO  owner/name of the repository (default: read from GIT_REMOTE)
# ---------------------------------------------------------------------------
set -euo pipefail
umask 022
cd "$(dirname "$0")"

DRY_RUN=0
ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --yes)     ASSUME_YES=1 ;;
        -h|--help) sed -n '3,27p' "${0:t}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "✗ Unknown option: $arg" >&2; exit 64 ;;
    esac
done

APP_NAME="Stoker"
DIST="target/dist"
CHANGELOG="CHANGELOG.md"
MIN_MACOS="14 (Sonoma)"
GIT_REMOTE="${GIT_REMOTE:-origin}"
WORK=""
MOUNT=""

cleanup() {
    if [[ -n "$MOUNT" ]]; then
        hdiutil detach "$MOUNT" -quiet 2>/dev/null || hdiutil detach "$MOUNT" -force -quiet 2>/dev/null || true
        rmdir "$MOUNT" 2>/dev/null || true
    fi
    [[ -n "$WORK" ]] && rm -rf "$WORK"
    return 0
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
WORK="$(mktemp -d)"

die() { echo "✗ $*" >&2; exit 1; }

# ── Preflight ────────────────────────────────────────────────────────────────
command -v gh >/dev/null 2>&1 || die "The GitHub CLI is not installed: brew install gh"
gh auth status >/dev/null 2>&1 || die "The GitHub CLI is not logged in: gh auth login"
git remote get-url "$GIT_REMOTE" >/dev/null 2>&1 || die "There is no Git remote \"$GIT_REMOTE\"."

REPO="${GITHUB_REPO:-}"
if [[ -z "$REPO" ]]; then
    REPO="$(git remote get-url "$GIT_REMOTE" | sed -E 's#^(git@[^:]+:|ssh://[^/]+/|https?://[^/]+/)##; s#\.git$##')"
fi
[[ "$REPO" =~ ^[^/]+/[^/]+$ ]] || die "Could not read owner/name from the remote \"$GIT_REMOTE\". Set GITHUB_REPO."

# ── Choose the DMG ───────────────────────────────────────────────────────────
DMGS=($DIST/*.dmg(N.om))
(( ${#DMGS} )) || die "There is no DMG in $DIST. Run ./build.sh --dist first."

CANDIDATES=()
SKIPPED=()
for dmg in "${DMGS[@]}"; do
    if [[ -f "$dmg.sha256" ]]; then
        CANDIDATES+=("$dmg")
    else
        SKIPPED+=("$dmg")
    fi
done

echo "DMGs in $DIST:"
for (( i = 1; i <= ${#CANDIDATES}; i++ )); do
    dmg="${CANDIDATES[$i]}"
    printf '  %d) %-32s %4d MB  %s\n' "$i" "${dmg:t}" $(( ($(stat -f %z "$dmg") + 524288) / 1048576 )) \
        "$(stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$dmg")"
done
for dmg in "${SKIPPED[@]}"; do
    printf '  -) %-32s skipped, %s is missing\n' "${dmg:t}" "${dmg:t}.sha256"
done
(( ${#CANDIDATES} )) || die "No DMG in $DIST has a .sha256 file next to it. Rebuild with ./build.sh --dist."

if (( ${#CANDIDATES} == 1 )); then
    PROMPT="Which DMG? [1, q to cancel, Enter for 1] "
else
    PROMPT="Which DMG? [1-${#CANDIDATES}, q to cancel] "
fi
DMG=""
while [[ -z "$DMG" ]]; do
    printf '%s' "$PROMPT"
    read -r CHOICE || die "No DMG selected."
    [[ -z "$CHOICE" && ${#CANDIDATES} -eq 1 ]] && CHOICE=1
    case "$CHOICE" in
        q|Q) echo "Canceled."; exit 0 ;;
        <->) (( CHOICE >= 1 && CHOICE <= ${#CANDIDATES} )) && DMG="${CANDIDATES[$CHOICE]}" ;;
    esac
    [[ -n "$DMG" ]] || echo "  Please enter a number from the list."
done
DMG_NAME="${DMG:t}"
SHA_FILE="$DMG.sha256"

# ── Check the DMG ────────────────────────────────────────────────────────────
echo "▸ Checking $DMG_NAME …"
SHA_LINE="$(<"$SHA_FILE")"
SHA="${SHA_LINE%% *}"
[[ "$SHA" =~ ^[0-9a-f]{64}$ && "${SHA_LINE##* }" == "$DMG_NAME" ]] \
    || die "${SHA_FILE:t} does not contain a SHA-256 for $DMG_NAME."
( cd "$DIST" && shasum -a 256 -c "${SHA_FILE:t}" >/dev/null 2>&1 ) || die "$DMG_NAME does not match ${SHA_FILE:t}."

xcrun stapler validate "$DMG" >/dev/null 2>&1 \
    || die "$DMG_NAME has no notarization ticket. Build it with ./build.sh --dist, without --no-sign or --no-notarize."
SPCTL="$(spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 || true)"
[[ "$SPCTL" == *"source=Notarized Developer ID"* ]] || die "Gatekeeper rejects $DMG_NAME: $SPCTL"
SIGNER="$(sed -n 's/^origin=//p' <<< "$SPCTL")"

MOUNT="$(mktemp -d)"
MOUNT="${MOUNT:A}"
if diskutil image -h >/dev/null 2>&1; then
    ATTACH=(diskutil image attach --plist --nobrowse --readOnly --mountPoint "$MOUNT" "$DMG")
else
    ATTACH=(hdiutil attach -plist -nobrowse -readonly -mountpoint "$MOUNT" "$DMG")
fi
"${ATTACH[@]}" > "$WORK/attach.plist" 2> "$WORK/attach.log" || die "Could not mount $DMG_NAME: $(<"$WORK/attach.log")"
# A DMG that is already mounted, for example opened in Finder, is not mounted
# again. Both tools then report the existing volume and ignore the mount point.
VOLUME=""
for (( i = 0; ; i++ )); do
    plutil -extract "system-entities.$i" xml1 -o /dev/null "$WORK/attach.plist" >/dev/null 2>&1 || break
    VOLUME="$(plutil -extract "system-entities.$i.mount-point" raw -o - "$WORK/attach.plist" 2>/dev/null)" && break
    VOLUME=""
done
if [[ "${VOLUME:A}" != "$MOUNT" ]]; then
    rmdir "$MOUNT"
    MOUNT=""
    [[ -n "$VOLUME" ]] || die "$DMG_NAME contains no volume that can be mounted."
    die "$DMG_NAME is already mounted at $VOLUME. Eject it and try again."
fi
APP="$MOUNT/$APP_NAME.app"
[[ -d "$APP" ]] || die "$DMG_NAME does not contain $APP_NAME.app."
codesign --verify --deep --strict "$APP" 2>/dev/null || die "$APP_NAME.app in $DMG_NAME has no valid signature."
SPCTL="$(spctl -a -t exec -vv "$APP" 2>&1 || true)"
[[ "$SPCTL" == *"source=Notarized Developer ID"* ]] || die "Gatekeeper rejects $APP_NAME.app: $SPCTL"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
hdiutil detach "$MOUNT" -quiet
rmdir "$MOUNT" 2>/dev/null || true
MOUNT=""
[[ "$DMG_NAME" == "$APP_NAME-$VERSION.dmg" ]] || die "$DMG_NAME contains version $VERSION, expected $APP_NAME-$VERSION.dmg."

TAG="v$VERSION"
PRERELEASE=0
[[ "$VERSION" == *-* ]] && PRERELEASE=1   # for example 1.1.0-beta.1

# ── Tag ──────────────────────────────────────────────────────────────────────
echo "▸ Checking tag $TAG …"
git fetch -q "$GIT_REMOTE"
REMOTE_TAG_COMMIT="$(git ls-remote --tags "$GIT_REMOTE" "refs/tags/$TAG^{}" | cut -f1)"
[[ -n "$REMOTE_TAG_COMMIT" ]] || REMOTE_TAG_COMMIT="$(git ls-remote --tags "$GIT_REMOTE" "refs/tags/$TAG" | cut -f1)"
LOCAL_TAG_COMMIT="$(git rev-parse -q --verify "refs/tags/$TAG^{commit}" 2>/dev/null || true)"

CREATE_TAG=0
PUSH_TAG=0
if [[ -n "$REMOTE_TAG_COMMIT" ]]; then
    if [[ -z "$LOCAL_TAG_COMMIT" ]]; then
        git fetch -q "$GIT_REMOTE" "refs/tags/$TAG:refs/tags/$TAG"
        LOCAL_TAG_COMMIT="$(git rev-parse "refs/tags/$TAG^{commit}")"
    fi
    [[ "$LOCAL_TAG_COMMIT" == "$REMOTE_TAG_COMMIT" ]] \
        || die "The local tag $TAG and the one on $GIT_REMOTE point to different commits."
    TAG_COMMIT="$REMOTE_TAG_COMMIT"
elif [[ -n "$LOCAL_TAG_COMMIT" ]]; then
    TAG_COMMIT="$LOCAL_TAG_COMMIT"
    PUSH_TAG=1
else
    [[ -z "$(git status --porcelain)" ]] || die "The working tree has uncommitted changes. Commit them first."
    TAG_COMMIT="$(git rev-parse HEAD)"
    CREATE_TAG=1
    PUSH_TAG=1
fi

[[ -n "$(git branch -r --contains "$TAG_COMMIT" --list "$GIT_REMOTE/*")" ]] \
    || die "Commit ${TAG_COMMIT:0:8} is not on any branch of $GIT_REMOTE. Push it first."
git show "$TAG_COMMIT:Info.plist" > "$WORK/Info.plist"
TAG_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$WORK/Info.plist" 2>/dev/null || true)"
[[ "$TAG_VERSION" == "$VERSION" ]] \
    || die "Commit ${TAG_COMMIT:0:8} has version ${TAG_VERSION:-?} in Info.plist, the DMG has $VERSION."

git show "$TAG_COMMIT:$CHANGELOG" > "$WORK/changelog.md" 2>/dev/null \
    || die "Commit ${TAG_COMMIT:0:8} does not contain $CHANGELOG."
grep -Eq "^## \[${VERSION//./\\.}\] - [0-9]{4}-[0-9]{2}-[0-9]{2}" "$WORK/changelog.md" \
    || die "$CHANGELOG in ${TAG_COMMIT:0:8} has no dated entry \"## [$VERSION] - YYYY-MM-DD\"."
NOTES_FILE="$WORK/notes.md"
# The section for this version, without the link references at the end of the file.
awk -v hdr="## [$VERSION]" '
    index($0, hdr) == 1 { g = 1; next }
    g && (/^## \[/ || /^\[[^]]+\]: /) { exit }
    g { print }
' "$WORK/changelog.md" > "$NOTES_FILE"
[[ -n "$(tr -d '[:space:]' < "$NOTES_FILE")" ]] || die "The entry for $VERSION in $CHANGELOG is empty."

cat >> "$NOTES_FILE" <<EOF

### Installation

Signed with an Apple Developer ID and notarized by Apple. Requires macOS $MIN_MACOS or later on Apple Silicon. Open the DMG below and drag $APP_NAME to the Applications folder. The file \`$DMG_NAME.sha256\` contains the SHA-256 checksum of the DMG.
EOF

# ── Release ──────────────────────────────────────────────────────────────────
EXISTING_DRAFT=0
if RELEASE_STATE="$(gh release view "$TAG" -R "$REPO" --json isDraft --jq '.isDraft' 2>/dev/null)"; then
    [[ "$RELEASE_STATE" == "true" ]] \
        || die "$REPO already has a published release $TAG: https://github.com/$REPO/releases/tag/${TAG//+/%2B}"
    EXISTING_DRAFT=1
fi

echo
echo "  Repository:  $REPO"
echo "  DMG:         $DMG_NAME (signed by ${SIGNER:-unknown}, notarized)"
echo "  SHA-256:     $SHA"
echo "  Tag:         $TAG → ${TAG_COMMIT:0:8} $(git log -1 --format=%s "$TAG_COMMIT")$( (( CREATE_TAG )) && echo ' (new)' || true)"
echo "  Release:     $( (( EXISTING_DRAFT )) && echo 'update existing draft' || echo 'new'), $( (( PRERELEASE )) && echo 'pre-release' || echo 'marked as latest')"
echo "  Notes:"
sed 's/^/    │ /' "$NOTES_FILE"
echo

if (( DRY_RUN )); then
    echo "✓ Dry run: all checks passed, nothing was published."
    exit 0
fi
if (( ! ASSUME_YES )); then
    printf 'Publish %s on %s? [y/N] ' "$TAG" "$REPO"
    read -r ANSWER || ANSWER=""
    [[ "$ANSWER" == [yY]* ]] || { echo "Canceled."; exit 0; }
fi

if (( CREATE_TAG )); then
    echo "▸ Tagging ${TAG_COMMIT:0:8} as $TAG …"
    git tag -a "$TAG" -m "$APP_NAME $VERSION" "$TAG_COMMIT"
fi
if (( PUSH_TAG )); then
    echo "▸ Pushing $TAG to $GIT_REMOTE …"
    git push -q "$GIT_REMOTE" "refs/tags/$TAG"
fi

TITLE="$APP_NAME $VERSION"
FILES=("$DMG" "$SHA_FILE")
if (( EXISTING_DRAFT )); then
    echo "▸ Uploading to the existing draft …"
    gh release upload "$TAG" "${FILES[@]}" -R "$REPO" --clobber
    gh release edit "$TAG" -R "$REPO" --title "$TITLE" --notes-file "$NOTES_FILE" >/dev/null
else
    echo "▸ Creating the draft release and uploading …"
    CREATE_ARGS=("$TAG" "${FILES[@]}" -R "$REPO" --verify-tag --draft --title "$TITLE" --notes-file "$NOTES_FILE")
    (( PRERELEASE )) && CREATE_ARGS+=(--prerelease)
    gh release create "${CREATE_ARGS[@]}" >/dev/null
fi

echo "▸ Checking the uploaded files …"
RELEASE_ID="$(gh release view "$TAG" -R "$REPO" --json databaseId --jq '.databaseId')"
gh api "repos/$REPO/releases/$RELEASE_ID/assets" --jq '.[] | [.name, .digest] | @tsv' > "$WORK/assets.tsv"
(( $(wc -l < "$WORK/assets.tsv") == ${#FILES} )) \
    || die "The draft contains files other than ${(j:, :)${FILES[@]:t}}. Check it on GitHub before publishing."
for file in "${FILES[@]}"; do
    expected="sha256:$(shasum -a 256 "$file" | cut -d' ' -f1)"
    actual="$(awk -F '\t' -v name="${file:t}" '$1 == name { print $2 }' "$WORK/assets.tsv")"
    [[ "$actual" == "$expected" ]] \
        || die "GitHub reports ${actual:-no checksum} for ${file:t}, expected $expected. The release stays a draft."
done

echo "▸ Publishing …"
if (( PRERELEASE )); then
    gh release edit "$TAG" -R "$REPO" --draft=false --prerelease --latest=false >/dev/null
else
    gh release edit "$TAG" -R "$REPO" --draft=false --prerelease=false --latest >/dev/null
fi

DOWNLOAD="$(gh release view "$TAG" -R "$REPO" --json assets \
    --jq ".assets[] | select(.name == \"$DMG_NAME\") | .url")"
echo "✓ Published: $(gh release view "$TAG" -R "$REPO" --json url --jq '.url')"
echo "  Download:  $DOWNLOAD"
