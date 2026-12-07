#!/bin/bash
set -e
set -o pipefail
export PATH="$PATH:$DP_DATASAFED_BIN_PATH"
export DATASAFED_BACKEND_BASE_PATH="$DP_BACKUP_BASE_PATH"
mkdir -p ${DATA_DIR}
data_protection_file=${DATA_DIR}/.kb-data-protection
# A restore pod can be killed after this script finished (its restore-manager
# container outlives it), and the retry would find the restored data and fail
# the guard below. The done record names the backup restored, so the retry of a
# finished restore succeeds without redoing it, and a crashed one extracts again.
done_file=${DATA_DIR}/.kb-data-protection-done
restore_id="${DP_BACKUP_NAME}"
if [ -f "${done_file}" ] && [ "$(cat "${done_file}")" == "${restore_id}" ]; then
  echo "${restore_id} is already restored to ${DATA_DIR}"
  # killed between writing the record and removing the placeholder
  rm -f "${data_protection_file}"
  sync
  exit 0
fi
# another restore's record, with its placeholder left by a kill, would let this
# restore past the guard below and leave a volume whose record names the other
if [ -f "${done_file}" ]; then
  echo "${DATA_DIR} holds a restore of $(cat "${done_file}"), not ${restore_id}"
  exit 1
fi
res=`find ${DATA_DIR} -type f`
if [ ! -z "${res}" ] && [ ! -f ${data_protection_file} ]; then
  echo "${DATA_DIR} is not empty! Please make sure that the directory is empty before restoring the backup."
  exit 1
fi
# touch placeholder file
touch ${data_protection_file}

backupFile="${DP_BACKUP_NAME}.tar.zst"
if [ "$(datasafed list ${backupFile})" == "${backupFile}" ]; then
   datasafed pull -d zstd-fastest "${backupFile}" - | tar -xvf - -C ${DATA_DIR}
else
   datasafed pull "${DP_BACKUP_NAME}.tar.gz" - | tar -xzvf - -C ${DATA_DIR}
fi
# A backup taken before the role record was left out of it names the pod it
# came from; restored to every pod it would mislead the start script.
rm -f "${DATA_DIR}/.kb_last_role" "${DATA_DIR}/.kb_last_role.tmp"
sync
# written whole, then renamed, so a retry never reads a partial record
if ! { echo "${restore_id}" > "${done_file}.tmp" && mv "${done_file}.tmp" "${done_file}"; }; then
  echo "Failed to record the restore in ${done_file}"
  exit 1
fi
sync
rm -rf ${data_protection_file} && sync
