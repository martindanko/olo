#!/bin/bash
# Add .deb packages to a flat apt repository in a folder.
#
#   tools/apt-repo.sh REPO_DIR PACKAGE.deb…
#
# A flat repository (no dists/ folders) is what one GitHub release can
# hold: its files sit side by side, and apt reads them from
#   deb [signed-by=/etc/apt/keyrings/olo.gpg] https://github.com/OWNER/olo/releases/download/apt ./
#
# Each package's stanza replaces the one of the same name in
# REPO_DIR/Packages, if there is one, so a package not built this time
# (olo-wallpapers, most days) stays listed. Each .deb is copied in under
# a name GitHub keeps as it is ('+' and '~' become '.'). The Release file
# is signed with the GnuPG key APT_SIGNING_KEY names, when it is set, into
# InRelease and Release.gpg.
set -euo pipefail
REPO=${1:?usage: tools/apt-repo.sh REPO_DIR PACKAGE.deb…}
shift
mkdir -p "$REPO"
touch "$REPO/Packages"
for deb in "$@"; do
    name=$(dpkg-deb -f "$deb" Package)
    file=$(basename "$deb" | tr '+~' '..')
    cp "$deb" "$REPO/$file"
    stanza=$(cd "$REPO" && dpkg-scanpackages --multiversion "$file" /dev/null 2>/dev/null \
        | sed "s|^Filename: .*|Filename: ./$file|")
    # Drop the old stanza of this package (stanzas are separated by blank lines).
    awk -v RS= -v ORS='\n\n' -v name="$name" '$0 !~ ("(^|\n)Package: " name "\n")' "$REPO/Packages" > "$REPO/Packages.new"
    printf '%s\n\n' "$stanza" >> "$REPO/Packages.new"
    mv "$REPO/Packages.new" "$REPO/Packages"
done
gzip -9nkf "$REPO/Packages"
rm -f "$REPO/Release" "$REPO/InRelease" "$REPO/Release.gpg"
(cd "$REPO" && apt-ftparchive \
    -o APT::FTPArchive::Release::Origin=Olo \
    -o APT::FTPArchive::Release::Label=Olo \
    -o APT::FTPArchive::Release::Suite=stable \
    -o APT::FTPArchive::Release::Description="Olo Desktop, built from source" \
    release . > Release.new && mv Release.new Release)
if [ -n "${APT_SIGNING_KEY:-}" ]; then
    gpg --batch --yes --local-user "$APT_SIGNING_KEY" --clearsign -o "$REPO/InRelease" "$REPO/Release"
    gpg --batch --yes --local-user "$APT_SIGNING_KEY" -abs -o "$REPO/Release.gpg" "$REPO/Release"
fi
