#!/usr/bin/env bash
# Створює локальний самопідписаний сертифікат "ListenerHelper Dev" для підпису збірок.
# Навіщо: macOS прив'язує дозволи (мікрофон, запис екрана) до підпису програми.
# З ad-hoc підписом кожна нова збірка — "нова програма", і дозволи злітають.
# З постійним сертифікатом дозвіл дається один раз.
#
# Сертифікат НЕ додається в довірені і не дає жодних прав у системі —
# він лише робить підпис стабільним. Видалити: Keychain Access → login → "ListenerHelper Dev".
set -euo pipefail

NAME="ListenerHelper Dev"
KEYCHAIN="${1:-$HOME/Library/Keychains/login.keychain-db}"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "Сертифікат «${NAME}» уже є."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/id.p12" -passout pass:listenerhelper 2>/dev/null

security import "$TMP/id.p12" -k "$KEYCHAIN" -P listenerhelper -T /usr/bin/codesign >/dev/null
echo "Готово: сертифікат «${NAME}» додано в $(basename "$KEYCHAIN")."
echo "Тепер запусти ./build.sh — збірка буде підписана ним."
