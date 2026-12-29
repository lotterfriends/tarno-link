#!/usr/bin/env bash
# Ersetzt den Server bei einem Webhoster mit Phusion Passenger (z. B. Plesk)
# per FTP und startet ihn neu:
#
#   server/deploy-ftp.sh server/dist/tarno-link-server.cjs
#
# Die Datei wird erst unter anderem Namen hochgeladen und tritt an die Stelle
# der alten, wenn sie vollständig ist. Die alte bleibt als <Datei>.prev liegen;
# zum Zurückgehen umbenennen und die App neu starten.
#
# Einstellungen aus der Umgebung:
#   FTP_HOST, FTP_USER, FTP_PASSWORD
#   FTP_REMOTE_DIR    Anwendungsstamm, vom Startordner des FTP-Zugangs aus
#   FTP_REMOTE_FILE   Startdatei der App (tarno-link-server.cjs)
#   FTP_PORT          (21)
#   FTP_VERIFY_CERT   false nimmt ein selbst signiertes Zertifikat an
#   FTP_INSECURE      true = FTP ohne TLS, das Passwort geht im Klartext durchs Netz
#   APP_URL           Adresse des Servers, um danach zu prüfen, ob er antwortet
set -euo pipefail

fail() {
  echo "${GITHUB_ACTIONS:+::error::}$1" >&2
  exit 1
}

bundle=${1:?Aufruf: $0 <tarno-link-server.cjs>}
[ -s "$bundle" ] || fail "$bundle fehlt."
for name in FTP_HOST FTP_USER FTP_PASSWORD FTP_REMOTE_DIR; do
  [ -n "${!name-}" ] || fail "$name ist nicht gesetzt."
done
file=${FTP_REMOTE_FILE:-tarno-link-server.cjs}
dir=${FTP_REMOTE_DIR#/}
dir=${dir%/}
url="ftp://$FTP_HOST:${FTP_PORT:-21}/${dir:+$dir/}"

# In einer Datei, damit das Passwort nicht in der Prozessliste steht.
config=$(mktemp)
trap 'rm -f "$config"' EXIT
login="$FTP_USER:$FTP_PASSWORD"
login=${login//\\/\\\\}
printf 'user = "%s"\n' "${login//\"/\\\"}" > "$config"

ftp=(curl --config "$config" --fail --silent --show-error --connect-timeout 20 --retry 2)
if [ "${FTP_INSECURE-}" = true ]; then
  echo "${GITHUB_ACTIONS:+::warning::}FTP ohne TLS: Das Passwort geht im Klartext durchs Netz."
else
  ftp+=(--ssl-reqd)
  [ "${FTP_VERIFY_CERT-}" != false ] || ftp+=(--insecure)
fi

echo "$file wird hochgeladen"
"${ftp[@]}" --upload-file "$bundle" "$url$file.uploading"
size=$(stat -c %s "$bundle")
remote=$("${ftp[@]}" --head "$url$file.uploading" | tr -d '\r' | awk -F': ' 'tolower($1) == "content-length" { print $2 }')
[ "$remote" = "$size" ] || fail "Angekommen sind ${remote:-unbekannt viele} statt $size Bytes. Der alte Server ist unverändert."

# Mit Stern darf ein Befehl scheitern: Beim ersten Mal gibt es nichts wegzuräumen.
"${ftp[@]}" --list-only "$url" --output /dev/null \
  --quote "-*DELE $file.prev" --quote "-*RNFR $file" --quote "-*RNTO $file.prev" \
  --quote "-RNFR $file.uploading" --quote "-RNTO $file"
"${ftp[@]}" --ftp-create-dirs --upload-file /dev/null "${url}tmp/restart.txt"
echo "$file ist ersetzt, die alte Datei heißt $file.prev."

if [ -z "${APP_URL-}" ]; then
  echo "${GITHUB_ACTIONS:+::notice::}Mit APP_URL wird nach dem Update geprüft, ob der Server antwortet."
  exit 0
fi
# Passenger sieht nur alle paar Sekunden nach restart.txt, vorher antwortet der alte Server.
sleep "${RESTART_DELAY:-15}"
for _ in $(seq 1 6); do
  if curl --fail --silent --max-time 40 "${APP_URL%/}/health" | grep -q '"status":"ok"'; then
    echo "Der Server antwortet."
    if curl --fail --silent --max-time 40 --output /dev/null "${APP_URL%/}/$file"; then
      echo "${GITHUB_ACTIONS:+::warning::}Der Webserver liefert den Ordner der App aus: ${APP_URL%/}/$file lässt sich herunterladen. Einen leeren Ordner als Dokumentenstamm wählen, siehe README."
    fi
    exit 0
  fi
  sleep 3
done
fail "Die neue Datei ist hochgeladen, aber unter ${APP_URL%/}/health antwortet kein Server. Der Grund steht in seinem Log (LOG_FILE)."
