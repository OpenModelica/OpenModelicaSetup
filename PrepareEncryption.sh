#!/bin/sh
# Prepares an OpenModelica checkout for the encryption-enabled Windows release build
# (BuildWindowsRelease.sh with OM_ENABLE_ENCRYPTION=yes): clones or updates OMEncryption next to
# the OpenModelica sources, copies the public tool key into SEMLA and decrypts the private keys.
#
# usage: PrepareEncryption.sh <OpenModelica checkout, e.g. /c/dev/e/OM64bit> [OpenModelica branch or tag]
#
# OMEncryption is taken from the branch that matches the OpenModelica one: maintenance/vX.Y for
# maintenance/vX.Y and for the tags vX.Y.Z, master for anything else. The master of OMEncryption
# only fits the master of OpenModelica. A series whose maintenance branch does not exist in
# OMEncryption yet is built with master.
#
# Expects C:\OMEncryptionNeeds\OMPublicKey (a git checkout holding public_key_tool.pem).
# The passphrase of the private keys is taken from OM_ENCRYPTION_KEY_PW when set (the Jenkins
# job binds it from a credential), otherwise from C:\OMEncryptionNeeds\pass-gpg-key.txt.
# Not run with -x: the passphrase must not end up in the log.

OM_DIR=$1
OM_BRANCH=$2
NEEDS=/c/OMEncryptionNeeds
if [ -z "${OM_DIR}" ] || [ ! -d "${OM_DIR}" ]; then
  echo "ERROR: usage: $0 <OpenModelica checkout> [OpenModelica branch or tag]"
  exit 1
fi

set -e

# the MSYS login shell drops the Windows PATH; git comes from Git for Windows, as in
# BuildWindowsRelease.sh
export PATH=$PATH:/c/bin/git/bin:/c/Program\ Files/Git/bin

if [ ! -d "${OM_DIR}/OMEncryption" ]; then
  echo "Checkout ${OM_DIR}/OMEncryption"
  git clone https://github.com/OpenModelica/OMEncryption "${OM_DIR}/OMEncryption"
fi

echo "Updating ${NEEDS}/OMPublicKey"
git -C "${NEEDS}/OMPublicKey" pull
case "${OM_BRANCH}" in
  maintenance/v[0-9]*.[0-9]*) ENC_BRANCH="${OM_BRANCH}" ;;
  v[0-9]*.[0-9]*.[0-9]*) ENC_BRANCH="maintenance/$(echo "${OM_BRANCH}" | cut -d. -f1,2)" ;;
  *) ENC_BRANCH=master ;;
esac
git -C "${OM_DIR}/OMEncryption" fetch --prune origin
if ! git -C "${OM_DIR}/OMEncryption" rev-parse -q --verify "refs/remotes/origin/${ENC_BRANCH}" > /dev/null; then
  echo "WARNING: OMEncryption has no branch ${ENC_BRANCH}, using master"
  ENC_BRANCH=master
fi
echo "Updating ${OM_DIR}/OMEncryption to ${ENC_BRANCH}"
git -C "${OM_DIR}/OMEncryption" checkout -f -B "${ENC_BRANCH}" "origin/${ENC_BRANCH}"
git -C "${OM_DIR}/OMEncryption" log -1 --oneline

KEYS="${OM_DIR}/OMEncryption/3rdParty/SEMLA/src/openssl_keys"
cp "${NEEDS}/OMPublicKey/public_key_tool.pem" "${KEYS}/"

decrypt() {
  rm -f "${KEYS}/$1"
  OK=yes
  if [ -n "${OM_ENCRYPTION_KEY_PW}" ]; then
    printf '%s\n' "${OM_ENCRYPTION_KEY_PW}" | gpg --batch --passphrase-fd 0 -d "${KEYS}/$1.gpg" > "${KEYS}/$1" || OK=""
  else
    gpg --batch --passphrase-fd 0 -d "${KEYS}/$1.gpg" < "${NEEDS}/pass-gpg-key.txt" > "${KEYS}/$1" || OK=""
  fi
  # the redirection creates the file even when gpg fails
  if [ -z "${OK}" ] || [ ! -s "${KEYS}/$1" ]; then
    echo "ERROR: decryption of $1 failed"
    rm -f "${KEYS}/$1"
    exit 1
  fi
  echo "Decrypted $1"
}
decrypt private_key_lve.pem
decrypt private_key_tool.pem
