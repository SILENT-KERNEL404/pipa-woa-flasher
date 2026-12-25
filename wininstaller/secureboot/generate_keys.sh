#!/usr/bin/env bash
set -euo pipefail

# Generates a custom Xiaomi Pad 6 (pipa) Secure Boot + Custom Kernel Signers (CKS) PKI.
# Private keys stay inside $OUT_DIR/private and must NEVER be committed or uploaded as public artifacts.

OUT_DIR="${1:-./sb-keys}"
PFX_PASS="${2:-}"
MU_KEYS_INC="${3:-}"
PATCH_ONLY="${PATCH_ONLY:-0}"
OEM_NAME="PipaSB"
YEAR="$(date -u +%Y)"

if [ -z "$PFX_PASS" ]; then
  PFX_PASS="$(openssl rand -hex 24)"
fi

mkdir -p "$OUT_DIR/public" "$OUT_DIR/private"

# Prefer OpenSSL 3 if available on Git Bash / Linux
OPENSSL_BIN="${OPENSSL_BIN:-openssl}"
export MSYS_NO_PATHCONV=1

gen_ca() {
  local name="$1" cn="$2" bits="$3" issuer_key="${4:-}" issuer_crt="${5:-}"
  local key="$OUT_DIR/private/${name}.key"
  local crt="$OUT_DIR/public/${name}.pem"
  local der="$OUT_DIR/public/${name}.cer"
  local pfx="$OUT_DIR/private/${name}.pfx"
  local ext="$OUT_DIR/private/${name}.ext"

  cat >"$ext" <<EOF
basicConstraints=critical,CA:TRUE
keyUsage=critical,keyCertSign,cRLSign,digitalSignature
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid:always,issuer
EOF

  "$OPENSSL_BIN" genrsa -out "$key" "$bits" 2>/dev/null
  local csr="$OUT_DIR/private/${name}.csr"
  "$OPENSSL_BIN" req -new -sha256 -key "$key" -subj "/CN=${cn}" -out "$csr"
  if [ -z "$issuer_key" ]; then
    "$OPENSSL_BIN" x509 -req -sha256 -days 3650 \
      -in "$csr" -signkey "$key" \
      -extfile "$ext" -out "$crt"
  else
    "$OPENSSL_BIN" x509 -req -sha256 -days 3650 \
      -in "$csr" -CA "$issuer_crt" -CAkey "$issuer_key" -CAcreateserial \
      -extfile "$ext" -out "$crt"
  fi
  rm -f "$csr"
  "$OPENSSL_BIN" x509 -in "$crt" -outform DER -out "$der"
  "$OPENSSL_BIN" pkcs12 -export -out "$pfx" -inkey "$key" -in "$crt" \
    -passout "pass:${PFX_PASS}" -macalg sha256 >/dev/null
  rm -f "$ext"
}

gen_end() {
  local name="$1" cn="$2" bits="$3" eku="$4" issuer_key="$5" issuer_crt="$6" chain_crt="${7:-}"
  local key="$OUT_DIR/private/${name}.key"
  local csr="$OUT_DIR/private/${name}.csr"
  local crt="$OUT_DIR/public/${name}.pem"
  local der="$OUT_DIR/public/${name}.cer"
  local pfx="$OUT_DIR/private/${name}.pfx"
  local ext="$OUT_DIR/private/${name}.ext"

  cat >"$ext" <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=${eku}
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

  "$OPENSSL_BIN" genrsa -out "$key" "$bits" 2>/dev/null
  "$OPENSSL_BIN" req -new -sha256 -key "$key" -subj "/CN=${cn}" -out "$csr"
  "$OPENSSL_BIN" x509 -req -sha256 -days 3650 \
    -in "$csr" -CA "$issuer_crt" -CAkey "$issuer_key" -CAcreateserial \
    -extfile "$ext" -out "$crt"
  "$OPENSSL_BIN" x509 -in "$crt" -outform DER -out "$der"

  local certfile_args=()
  if [ -n "$chain_crt" ]; then
    certfile_args=(-certfile "$chain_crt")
  fi
  "$OPENSSL_BIN" pkcs12 -export -out "$pfx" -inkey "$key" -in "$crt" \
    "${certfile_args[@]}" -passout "pass:${PFX_PASS}" -macalg sha256 >/dev/null
  rm -f "$csr" "$ext"
}

if [ "$PATCH_ONLY" != "1" ]; then
  echo "Generating ${OEM_NAME} custom Secure Boot PKI..."
  # Platform Key & Key Exchange Key (UEFI Secure Boot + SiPolicy signing)
  gen_ca "${OEM_NAME}-RootPK" "${OEM_NAME} Root Platform Key" 4096
  gen_end "${OEM_NAME}-KEK" "${OEM_NAME} KEK Secure Boot" 4096 "codeSigning,1.3.6.1.4.1.311.79.2.1" \
    "$OUT_DIR/private/${OEM_NAME}-RootPK.key" "$OUT_DIR/public/${OEM_NAME}-RootPK.pem" \
    "$OUT_DIR/public/${OEM_NAME}-RootPK.pem"

  # Code Signing CA chain (Root -> CA -> PCA -> KMCI / UMCI)
  gen_ca "${OEM_NAME}-Root" "${OEM_NAME} Root CA" 4096
  gen_ca "${OEM_NAME}-CA" "${OEM_NAME} Intermediate CA" 4096 \
    "$OUT_DIR/private/${OEM_NAME}-Root.key" "$OUT_DIR/public/${OEM_NAME}-Root.pem"
  gen_ca "${OEM_NAME}-PCA" "${OEM_NAME} Production PCA ${YEAR}" 4096 \
    "$OUT_DIR/private/${OEM_NAME}-CA.key" "$OUT_DIR/public/${OEM_NAME}-CA.pem"

  cat "$OUT_DIR/public/${OEM_NAME}-PCA.pem" \
      "$OUT_DIR/public/${OEM_NAME}-CA.pem" \
      "$OUT_DIR/public/${OEM_NAME}-Root.pem" > "$OUT_DIR/public/${OEM_NAME}-Chain.pem"

  gen_end "${OEM_NAME}-KMCI" "${OEM_NAME} KMCI Codesigning" 2048 "codeSigning" \
    "$OUT_DIR/private/${OEM_NAME}-PCA.key" "$OUT_DIR/public/${OEM_NAME}-PCA.pem" \
    "$OUT_DIR/public/${OEM_NAME}-Chain.pem"

  gen_end "${OEM_NAME}-UMCI" "${OEM_NAME} UMCI Codesigning" 2048 "codeSigning" \
    "$OUT_DIR/private/${OEM_NAME}-PCA.key" "$OUT_DIR/public/${OEM_NAME}-PCA.pem" \
    "$OUT_DIR/public/${OEM_NAME}-Chain.pem"
fi

# Build thumbprints summary (public info only)
: > "$OUT_DIR/public/cert_thumbprints.txt"
for f in "$OUT_DIR/public"/*.cer; do
  base="$(basename "$f")"
  fp="$("$OPENSSL_BIN" x509 -in "$f" -inform DER -noout -fingerprint -sha256 | cut -d= -f2)"
  subj="$("$OPENSSL_BIN" x509 -in "$f" -inform DER -noout -subject)"
  echo "${base} | ${subj} | SHA256=${fp}" >> "$OUT_DIR/public/cert_thumbprints.txt"
done
cat "$OUT_DIR/public/cert_thumbprints.txt"

# Patch Mu-Silicium SecureBoot-Keys.inc if provided (keeps Microsoft KEK/db/dbx intact)
if [ -n "$MU_KEYS_INC" ] && [ -f "$MU_KEYS_INC" ]; then
  python3 - "$MU_KEYS_INC" "$OUT_DIR/public/${OEM_NAME}-RootPK.cer" "$OUT_DIR/public/${OEM_NAME}-KEK.cer" "$OUT_DIR/public/SecureBoot-Keys.inc" <<'PYEOF'
import sys, re, struct, uuid, pathlib

inc_path, pk_cer, kek_cer, out_path = sys.argv[1:5]
text = pathlib.Path(inc_path).read_text(encoding="utf-8")

# EFI_CERT_X509_GUID
X509_GUID = uuid.UUID("a5c059a1-94e4-4aa7-87b5-ab155c2bf072").bytes_le
PIPA_OWNER = uuid.UUID("8f63a5c1-4d2e-4f19-a08b-6e5f2e7a4c91").bytes_le
SILICIUM_OWNER = uuid.UUID("b547d339-dbe4-4408-9dab-daf44268ff3d")

def make_esl(cert_bytes: bytes, owner_le: bytes = PIPA_OWNER) -> bytes:
    sig_size = 16 + len(cert_bytes)
    list_size = 28 + sig_size
    return X509_GUID + struct.pack("<III", list_size, 0, sig_size) + owner_le + cert_bytes

def parse_pcd_bytes(src: str, name: str) -> bytes:
    m = re.search(rf"({re.escape(name)}\|\{{\s*)([^}}]+)(\s*\}})", src)
    if not m:
        raise RuntimeError(f"Could not find {name} in SecureBoot-Keys.inc")
    return bytes(int(x.strip(), 16) for x in m.group(2).split(",") if x.strip())

def format_pcd_bytes(bs: bytes) -> str:
    return ", ".join(f"0x{b:02X}" for b in bs)

def replace_pcd(src: str, name: str, new_bs: bytes) -> str:
    m = re.search(rf"({re.escape(name)}\|\{{)[^}}]+(\}})", src)
    if not m:
        raise RuntimeError(f"Could not replace {name}")
    return src[:m.start()] + f"{m.group(1)} {format_pcd_bytes(new_bs)} {m.group(2)}" + src[m.end():]

# Replace PK with PipaSB-RootPK
pk_esl = make_esl(pathlib.Path(pk_cer).read_bytes())
text = replace_pcd(text, "gMsCorePkgTokenSpaceGuid.PcdDefaultPk", pk_esl)

# Keep all Microsoft KEK entries, replace Project Silicium KEK with PipaSB-KEK
old_kek = parse_pcd_bytes(text, "gMsCorePkgTokenSpaceGuid.PcdDefaultKek")
kept_kek = bytearray()
off = 0
replaced_silicium = False
while off < len(old_kek):
    list_sz, hdr_sz, sig_sz = struct.unpack_from("<III", old_kek, off + 16)
    owner = uuid.UUID(bytes_le=old_kek[off + 28:off + 44])
    if owner == SILICIUM_OWNER:
        replaced_silicium = True
    else:
        kept_kek.extend(old_kek[off:off + list_sz])
    off += list_sz
kept_kek.extend(make_esl(pathlib.Path(kek_cer).read_bytes()))
assert off == len(old_kek), "KEK ESL parse length mismatch"
text = replace_pcd(text, "gMsCorePkgTokenSpaceGuid.PcdDefaultKek", bytes(kept_kek))

# Validate resulting ESLs
for pcd_name in ("gMsCorePkgTokenSpaceGuid.PcdDefaultPk", "gMsCorePkgTokenSpaceGuid.PcdDefaultKek", "gMsCorePkgTokenSpaceGuid.PcdDefaultDb"):
    bs = parse_pcd_bytes(text, pcd_name)
    o = 0
    cnt = 0
    while o < len(bs):
        lsz = struct.unpack_from("<I", bs, o + 16)[0]
        assert lsz >= 44 and o + lsz <= len(bs), f"Invalid ESL in {pcd_name}"
        o += lsz
        cnt += 1
    print(f"Verified {pcd_name}: {cnt} ESL entries, {len(bs)} bytes (replaced_silicium_kek={replaced_silicium})")

pathlib.Path(out_path).write_text(text, encoding="utf-8")
PYEOF
fi
