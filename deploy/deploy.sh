#!/usr/bin/env bash
# Run on the server by GitHub on every deployment (see .github/workflows/deploy.yml).
# Downloads the new image, swaps it in and rolls back if it does not respond.
# Usage: deploy.sh <image> <GitHub user>, reads the short-lived download token from stdin.
set -euo pipefail
umask 077
# Finish the swap even if the connection drops
trap '' HUP PIPE

image=$1
user=$2
read -r token
cd ~/ktmcp

# The login is used only for the download and leaves nothing on the server
login=$(mktemp -d)
trap 'rm -rf "$login"' EXIT
docker --config "$login" login "${image%%/*}" -u "$user" --password-stdin <<< "$token" > /dev/null 2>&1 || { echo "Could not log in to ${image%%/*}." >&2; exit 1; }
docker --config "$login" pull -q "$image"

echo "IMAGE=$image" > next/.env
# The container runs as another user. On the server the file is protected by the private ~/ktmcp folder.
chmod 644 next/web.env

files=(compose.yml web.env .env)
start() {
	docker compose up -d --force-recreate --remove-orphans --wait --wait-timeout 90
}

rm -rf previous
if [ -f .env ]; then
	mkdir previous
	cp -p "${files[@]}" previous/
fi
for file in "${files[@]}"; do mv "next/$file" "$file"; done
rm -rf next

if start; then
	# Keep only this and the previous version, so the disk does not fill up
	keep=$(cat .env previous/.env 2> /dev/null || true)
	docker image ls --format '{{.Repository}}:{{.Tag}}' "${image%:*}" | while read -r old; do
		grep -qxF "IMAGE=$old" <<< "$keep" || docker image rm "$old" > /dev/null || true
	done
	echo "Deployed: $image"
	exit 0
fi

echo "The new version does not respond." >&2
docker compose logs --tail 30 >&2 || true
if [ -d previous ]; then
	cp -p previous/{compose.yml,web.env,.env} .
	start && echo "The previous version is running again." >&2
else
	docker compose down || true
	rm -f "${files[@]}"
fi
exit 1
