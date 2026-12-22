#!/usr/bin/env bash
# Installed on the server as ~/deploy/ktmcp.sh (user pocmarana). The GitHub deploy key is pinned to this
# script in ~/.ssh/authorized_keys, so it can run nothing else. Reads the build archive from stdin.
# Prepares the new version alongside, swaps it in and rolls back if it does not respond.
# Works only in ~/ktmcp, with the PM2 process KtMcp and port 8092.
set -euo pipefail
umask 077
export PATH=/usr/local/bin:/usr/bin:/bin
# Finish the swap even if the connection drops
trap '' HUP PIPE

cd ~/ktmcp
exec 9> ~/deploy/ktmcp.lock
flock -n 9 || { echo "Another deployment is running." >&2; exit 1; }

limit=$((20 * 1024 * 1024))
# Give up when the upload stalls, so it cannot block later deployments
timeout 180 head -c $((limit + 1)) > upload.tar.gz || { rm -f upload.tar.gz; echo "The upload timed out." >&2; exit 1; }
exec < /dev/null
size=$(stat -c %s upload.tar.gz)

reject() {
	rm -rf upload.tar.gz next
	echo "$1" >&2
	exit "${2:-1}"
}

[ "$size" -gt 0 ] || reject "No archive received. This key can only deploy kt-mcp." 2
[ "$size" -le "$limit" ] || reject "The archive is too large."
list=$(tar -tzvf upload.tar.gz 2> /dev/null) || reject "Not a valid archive."
if grep -qv '^[-d]' <<< "$list"; then reject "The archive may contain only files and folders."; fi

rm -rf next
mkdir next
tar -xzf upload.tar.gz -C next build || reject "The archive has no build folder."
# Settings from GitHub (secret ENV_PRODUCTION)
if grep -q ' \.env\.production$' <<< "$list"; then
	tar -xzf upload.tar.gz -C next .env.production || reject "Could not read the settings."
fi
rm -f upload.tar.gz
[ -f .env ] || [ -f next/.env.production ] || reject "Missing settings: fill in the GitHub secret ENV_PRODUCTION."
for file in dist/index.js package.json package-lock.json; do
	[ -f "next/build/$file" ] || reject "Missing build/$file."
done
(cd next/build && npm ci --omit=dev --no-audit --no-fund) || reject "npm ci failed."
mkdir -p data

exists() {
	pm2 describe KtMcp > /dev/null 2>&1 9>&-
}

stop() {
	! exists || pm2 stop KtMcp 9>&-
}

start() {
	pm2 startOrRestart ecosystem.config.cjs --only KtMcp --update-env 9>&-
}

responds() {
	curl -fsS -o /dev/null -m 5 "http://127.0.0.1:8092/healthz"
}

healthy() {
	for _ in $(seq 1 10); do
		sleep 2
		responds && return 0
	done
	return 1
}

rm -rf web.old
stop || { rm -rf next; echo "Could not stop the running version." >&2; start || true; exit 1; }
if [ -d web ]; then mv web web.old; fi
mv next/build web
rm -f .env.old
if [ -f next/.env.production ]; then
	if [ -f .env ]; then cp -p .env .env.old; fi
	mv next/.env.production .env
fi
rm -rf next

if start && healthy; then
	# Makes it start again after a server reboot
	pm2 save > /dev/null 9>&- || true
	echo "Deployed."
	exit 0
fi

echo "The new version does not respond, rolling back." >&2
pm2 logs KtMcp --lines 30 --nostream >&2 9>&- || true
if [ -d web.old ]; then
	stop || true
	rm -rf web
	mv web.old web
	if [ -f .env.old ]; then mv .env.old .env; fi
	start && healthy && echo "The previous version is running again." >&2
fi
exit 1
