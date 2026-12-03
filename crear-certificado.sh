#!/bin/sh
# Crea el certificado local de firma "Aethryon Local" en tu llavero de inicio de sesión.
# Para quitarlo: security delete-identity -c "Aethryon Local"
set -eu
NAME="Aethryon Local"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then echo "Ya existe: $NAME"; exit 0; fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
umask 077
cat > "$T/c.cnf" <<CNF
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
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
P=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -name "$NAME" -out "$T/i.p12" -passout "pass:$P"
if [ "${1:-}" = "--solo-generar" ]; then echo "Generación correcta; no se importó nada."; exit 0; fi
security import "$T/i.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$P" -T /usr/bin/codesign
security find-identity -p codesigning | grep "$NAME" && echo "Listo."
