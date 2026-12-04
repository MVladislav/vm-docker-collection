#!/bin/sh
set -eu

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

USER_DIR="${HOME}/.local/share/code-server/User"
MACHINE_DIR="${HOME}/.local/share/code-server/Machine"
PROVISION_DIR="/etc/code-server/provision"
WORKSPACE="${WORKSPACE:-/home/coder/projects}"
FORCE_CONFIG_UPDATE="${FORCE_CONFIG_UPDATE:-false}"

# ---------------------------------------------------------------------------
# Credentials
# ---------------------------------------------------------------------------

# Fail fast when no credential is configured.
# code-server otherwise generates a random password and starts anyway.

if [ -z "${PASSWORD:-}" ] && [ -z "${HASHED_PASSWORD:-}" ]; then
  echo "provision: neither PASSWORD nor HASHED_PASSWORD is set in .env" >&2
  echo "provision:   PASSWORD=change-me" >&2
  echo "provision: or, to keep the password out of 'docker service inspect':" >&2
  echo "provision:   echo -n 'your-password' | argon2 \"some-salt\" -e" >&2
  echo "provision:   HASHED_PASSWORD=\$\$argon2i\$\$v=19\$\$...   # doubled dollars" >&2

  # The image entrypoint uses find -exec, which can hide child exit codes.
  kill -TERM "${PPID}" 2>/dev/null || exit 1
  exit 1
fi

# ---------------------------------------------------------------------------
# Directory initialization
# ---------------------------------------------------------------------------

mkdir -p \
  "${USER_DIR}" \
  "${MACHINE_DIR}" \
  "${WORKSPACE}"

# ---------------------------------------------------------------------------
# Configuration provisioning
# ---------------------------------------------------------------------------

# Provision a configuration file into a target directory.
#
# Behavior:
#   - Missing destination: install shipped configuration.
#   - FORCE_CONFIG_UPDATE=true: always overwrite destination.
#   - Changed shipped configuration: update destination.
#   - Unchanged shipped configuration: preserve user modifications.
#
# The stamp tracks the shipped version, not the current destination.

seed_if_changed() {
  _src="${PROVISION_DIR}/$1"
  _dir="$2"

  _name="${_src##*/}"
  _dst="${_dir}/${_name}"
  _stamp="${_dir}/.${_name}.provisioned"

  if [ ! -f "${_src}" ]; then
    echo "provision: WARN missing configuration '${_src}'" >&2
    return 0
  fi

  if [ ! -f "${_dst}" ]; then
    echo "provision: creating ${_dst}"
    install -m 0644 "${_src}" "${_dst}"

  elif [ "${FORCE_CONFIG_UPDATE}" = "true" ]; then
    echo "provision: force updating ${_dst}"
    install -m 0644 "${_src}" "${_dst}"

  elif [ ! -f "${_stamp}" ] || ! cmp -s "${_src}" "${_stamp}"; then
    echo "provision: updating ${_dst}"
    install -m 0644 "${_src}" "${_dst}"

  else
    # Shipped configuration unchanged: preserve browser modifications.
    chmod 0644 "${_dst}"
  fi

  # Remember the shipped version.
  install -m 0444 "${_src}" "${_stamp}"
}

# Provision identical configuration files into both directories.

for directory in "${USER_DIR}" "${MACHINE_DIR}"; do
  seed_if_changed settings.json "${directory}"
  seed_if_changed keybindings.json "${directory}"
done

# keyboardLayout.json is read from the user-data dir at workbench startup.
# It pins the concrete German mapping; settings.json only names the layout.
seed_if_changed keyboardLayout.json "${USER_DIR}"

# ---------------------------------------------------------------------------
# Extension provisioning
# ---------------------------------------------------------------------------

# Only install missing extensions.
# Avoid downloading everything on every container restart.

INSTALLED="$(code-server --list-extensions 2>/dev/null || true)"

for ext in \
  aaron-bond.better-comments \
  bierner.markdown-preview-github-styles \
  charliermarsh.ruff \
  eamodio.gitlens \
  esbenp.prettier-vscode \
  foxundermoon.shell-format \
  monosans.djlint \
  ms-python.debugpy \
  ms-python.python \
  ms-python.vscode-python-envs \
  mushan.vscode-paste-image \
  pkief.material-icon-theme \
  redhat.ansible \
  redhat.vscode-xml \
  redhat.vscode-yaml \
  samuelcolvin.jinjahtml \
  silofy.hackthebox \
  streetsidesoftware.code-spell-checker \
  streetsidesoftware.code-spell-checker-german \
  tamasfe.even-better-toml \
  timonwong.shellcheck \
  wayou.vscode-todo-highlight \
  yzane.markdown-pdf \
  yzhang.markdown-all-in-one
do
  if ! printf '%s\n' "${INSTALLED}" | grep -qx "${ext}"; then
    echo "provision: installing extension '${ext}'"

    # Never fail container startup because of marketplace connectivity.
    code-server --force --install-extension "${ext}" >/dev/null 2>&1 ||
      echo "provision: WARN could not install '${ext}'" >&2
  fi
done

echo "provision: initialization complete"
