#!/bin/sh
# Installs the playground on a machine of its own, or updates it: any Linux with systemd (Ubuntu,
# Debian, Arch...), x86-64 or ARM. Run it as root from a checkout of this repository, with the
# version of Koji to compile the programs with:
#
#     sudo deploy/install.sh 0.5.0
#
# It puts that release of Koji in /opt/koji (checked against its SHA256SUMS), the server, the
# sandbox and the page in /opt/koji-playground, and starts the service koji-playground of systemd
# (deploy/koji-playground.service), as the user koji-playground, and the timer
# koji-playground-update, which runs deploy/update.sh every hour: it updates the playground, through
# this script, when Koji has a new release or the checkout new commits.
set -eu

if [ $# -ne 1 ]; then
    echo "usage: sudo $0 <version of Koji, as 0.5.0>" >&2
    exit 2
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "$0: run it as root (sudo)" >&2
    exit 2
fi

version=$1
case $version in
'' | *[!0-9A-Za-z.-]*)
    echo "$0: not a version of Koji: '$version'" >&2
    exit 2
    ;;
esac

repository=$(cd "$(dirname "$0")/.." && pwd)
# The path goes in the unit of the updates as it is.
case $repository in
*[!0-9A-Za-z/._-]*)
    echo "$0: move the checkout to a path of letters, digits, '/', '.', '_' and '-': $repository" >&2
    exit 2
    ;;
esac

case $(uname -m) in
x86_64) architecture=x64 ;;
aarch64) architecture=arm64 ;;
*)
    echo "$0: Koji has no release for $(uname -m)" >&2
    exit 1
    ;;
esac

# The release, checked, in a directory of its own that goes away at the end.
name="koji-$version-linux-$architecture"
download=$(mktemp -d)
trap 'rm -rf "$download"' EXIT
base="https://github.com/koji-language/koji/releases/download/v$version"
echo "Koji $version ($architecture)"
curl -fsSL -o "$download/$name.tar.gz" "$base/$name.tar.gz"
curl -fsSL -o "$download/SHA256SUMS" "$base/SHA256SUMS"
(cd "$download" && grep " $name.tar.gz\$" SHA256SUMS | sha256sum -c --quiet -)
tar -xzf "$download/$name.tar.gz" -C "$download"

# The user of the service: it owns nothing, and cannot log in.
if ! id koji-playground > /dev/null 2>&1; then
    useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin koji-playground
fi

# Ubuntu lets only some programs make user namespaces (AppArmor); the sandbox needs to.
if [ -e /proc/sys/kernel/apparmor_restrict_unprivileged_userns ]; then
    echo 'kernel.apparmor_restrict_unprivileged_userns = 0' > /etc/sysctl.d/60-koji-playground.conf
    sysctl --quiet --load /etc/sysctl.d/60-koji-playground.conf
fi

# The server, built by the new release before anything is replaced: a build that fails leaves the
# service as it was.
"$download/$name/kojic" build "$repository/src/server.kj" -o "$download/playground"

# Koji, then the playground, each replaced whole.
rm -rf /opt/koji.new
mv "$download/$name" /opt/koji.new
rm -rf /opt/koji
mv /opt/koji.new /opt/koji

rm -rf /opt/koji-playground.new
mkdir -p /opt/koji-playground.new
cp "$download/playground" /opt/koji-playground.new/playground
cp -r "$repository/sandbox" "$repository/static" /opt/koji-playground.new/
# The commit installed, for deploy/update.sh to know when the checkout has a newer one.
git -c safe.directory="$repository" -C "$repository" rev-parse HEAD > /opt/koji-playground.new/commit 2> /dev/null || true
chmod -R u=rwX,go=rX /opt/koji /opt/koji-playground.new
rm -rf /opt/koji-playground
mv /opt/koji-playground.new /opt/koji-playground

cp "$repository/deploy/koji-playground.service" /etc/systemd/system/koji-playground.service
sed "s|@repository@|$repository|" "$repository/deploy/koji-playground-update.service" \
    > /etc/systemd/system/koji-playground-update.service
cp "$repository/deploy/koji-playground-update.timer" /etc/systemd/system/koji-playground-update.timer
systemctl daemon-reload
systemctl enable --quiet koji-playground
systemctl enable --quiet --now koji-playground-update.timer
systemctl restart koji-playground

echo "The playground runs: systemctl status koji-playground, journalctl -u koji-playground"
echo "It updates itself every hour: journalctl -u koji-playground-update"
