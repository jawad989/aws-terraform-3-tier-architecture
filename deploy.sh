#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="${ROOT_DIR}/app"
SSH_KEY="${HOME}/.ssh/id_ed25519"
SSH_USER="ubuntu"
REMOTE_APP_DIR="/home/ubuntu/app"
REMOTE_NODE_DIR="/home/ubuntu/node"
SSH_BASE_OPTS=(-i "${SSH_KEY}" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new)

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

read_tfvar() {
  local key="$1"
  local file="${ROOT_DIR}/terraform.tfvars"
  local value
  value="$(grep -E "^[[:space:]]*${key}[[:space:]]*=" "${file}" | tail -n 1 | sed -E 's/^[^=]*=[[:space:]]*"([^"]*)".*/\1/')"
  if [[ -z "${value}" ]]; then
    echo "Could not read ${key} from terraform.tfvars" >&2
    exit 1
  fi
  printf '%s' "${value}"
}

tf_output() {
  local name="$1"
  local value
  value="$(terraform -chdir="${ROOT_DIR}" output -raw "${name}" 2>/dev/null || true)"
  if [[ -z "${value}" ]]; then
    echo "Terraform output '${name}' is empty. Run terraform apply first." >&2
    exit 1
  fi
  printf '%s' "${value}"
}

wait_for_ssh() {
  local label="$1"
  shift
  local attempt
  for attempt in $(seq 1 30); do
    if ssh "$@" -o ConnectTimeout=5 "echo ssh-ready" >/dev/null 2>&1; then
      return 0
    fi
    echo "Waiting for SSH on ${label} (${attempt}/30)..."
    sleep 5
  done
  echo "SSH did not become ready on ${label}" >&2
  exit 1
}

require_cmd terraform
require_cmd ssh
require_cmd scp
require_cmd curl

if [[ ! -f "${SSH_KEY}" ]]; then
  echo "SSH private key not found: ${SSH_KEY}" >&2
  exit 1
fi

if [[ ! -f "${APP_DIR}/package.json" || ! -f "${APP_DIR}/server.js" ]]; then
  echo "Express app files are missing in ${APP_DIR}" >&2
  exit 1
fi

ALB_DNS="$(tf_output alb_dns_name)"
BASTION_IP="$(tf_output bastion_public_ip)"
APP_IP="$(tf_output app_private_ip)"
RDS_HOST="$(tf_output rds_endpoint)"
DB_PASSWORD="$(read_tfvar db_password)"

SSH_OPTS=("${SSH_BASE_OPTS[@]}" -J "${SSH_USER}@${BASTION_IP}")
APP_SSH=("${SSH_USER}@${APP_IP}")

echo "Bastion: ${BASTION_IP}"
echo "App private IP: ${APP_IP}"
echo "ALB: ${ALB_DNS}"

wait_for_ssh "bastion ${BASTION_IP}" "${SSH_BASE_OPTS[@]}" "${SSH_USER}@${BASTION_IP}"
wait_for_ssh "app ${APP_IP} via bastion" "${SSH_OPTS[@]}" "${APP_SSH[@]}"

ssh "${SSH_OPTS[@]}" "${APP_SSH[@]}" "mkdir -p '${REMOTE_APP_DIR}' '${REMOTE_NODE_DIR}'"

scp "${SSH_OPTS[@]}" \
  "${APP_DIR}/package.json" \
  "${APP_DIR}/package-lock.json" \
  "${APP_DIR}/server.js" \
  "${SSH_USER}@${APP_IP}:${REMOTE_APP_DIR}/"

ssh "${SSH_OPTS[@]}" "${APP_SSH[@]}" bash -s <<EOF
set -euo pipefail

echo "Checking outbound internet through the NAT gateway..."
for attempt in \$(seq 1 30); do
  if curl -fsS --max-time 8 https://nodejs.org/dist/index.json >/dev/null; then
    break
  fi
  if [[ "\${attempt}" -eq 30 ]]; then
    echo "Private instance cannot reach the internet through NAT." >&2
    exit 1
  fi
  sleep 5
done

if ! ldconfig -p | grep -q 'libatomic\\.so\\.1'; then
  echo "Installing libatomic1 required by Node.js LTS..."
  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y libatomic1
fi

if [[ ! -x "${REMOTE_NODE_DIR}/bin/node" ]]; then
  echo "Downloading Node.js LTS on the instance..."
  NODE_VERSION="\$(curl -fsSL https://nodejs.org/dist/index.json | python3 -c 'import json,sys; releases=json.load(sys.stdin); print(next(item["version"] for item in releases if item.get("lts")))')"
  TARBALL="node-\${NODE_VERSION}-linux-x64.tar.gz"
  curl -fsSL "https://nodejs.org/dist/\${NODE_VERSION}/\${TARBALL}" -o "/tmp/\${TARBALL}"
  tar -xzf "/tmp/\${TARBALL}" -C "${REMOTE_NODE_DIR}" --strip-components=1
  rm -f "/tmp/\${TARBALL}"
fi

export PATH="${REMOTE_NODE_DIR}/bin:\${PATH}"
echo "Node: \$(node -v)"
echo "npm: \$(npm -v)"
node -v >/dev/null
npm -v >/dev/null

echo "Installing app dependencies on the instance..."
cd "${REMOTE_APP_DIR}"
npm ci --omit=dev

umask 077
cat > "${REMOTE_APP_DIR}/.env" <<ENV
PORT=3000
HOST=0.0.0.0
PGHOST=${RDS_HOST}
PGPORT=5432
PGDATABASE=appdb
PGUSER=appuser
PGPASSWORD=${DB_PASSWORD}
PGSSL=true
ENV

if [[ -f "${REMOTE_APP_DIR}/server.pid" ]]; then
  OLD_PID="\$(cat "${REMOTE_APP_DIR}/server.pid" || true)"
  if [[ -n "\${OLD_PID}" ]] && kill -0 "\${OLD_PID}" >/dev/null 2>&1; then
    kill "\${OLD_PID}" || true
    sleep 1
  fi
fi

pkill -f "node server.js" >/dev/null 2>&1 || true

set -a
source "${REMOTE_APP_DIR}/.env"
set +a

cd "${REMOTE_APP_DIR}"
nohup node server.js > "${REMOTE_APP_DIR}/server.log" 2>&1 &
echo \$! > "${REMOTE_APP_DIR}/server.pid"
sleep 2

if ! kill -0 "\$(cat "${REMOTE_APP_DIR}/server.pid")" >/dev/null 2>&1; then
  echo "Server failed to start. Last log lines:"
  tail -n 50 "${REMOTE_APP_DIR}/server.log" || true
  exit 1
fi

echo "Server started with PID \$(cat "${REMOTE_APP_DIR}/server.pid")"
EOF

echo
echo "Waiting for the ALB target to become healthy..."
for attempt in $(seq 1 50); do
  if curl -fsS "http://${ALB_DNS}/health" >/dev/null 2>&1; then
    break
  fi
  if [[ "${attempt}" -eq 50 ]]; then
    echo "App health check through the ALB failed. Inspect ${REMOTE_APP_DIR}/server.log on the instance." >&2
    exit 1
  fi
  sleep 3
done

echo "App health:"
curl -fsS "http://${ALB_DNS}/health"
echo
echo "DB health:"
curl -sS "http://${ALB_DNS}/health/db" || true
echo
echo
echo "Postman:"
echo "  GET http://${ALB_DNS}/health"
echo "  GET http://${ALB_DNS}/health/db"
