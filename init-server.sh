#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this script as root"
  exit 1
fi

MODE="${1:-}"
if [ -z "$MODE" ]; then
  echo "Usage:"
  echo "  $0 bootstrap --user <name> --pubkey-file <path>"
  echo "  $0 harden-ssh [--disable-root-login]"
  exit 1
fi
shift || true

USERNAME=""
PUBKEY_FILE=""
DISABLE_ROOT_LOGIN="false"

log() {
  printf '\n[INFO] %s\n' "$1"
}

die() {
  printf '\n[ERROR] %s\n' "$1" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --user)
        USERNAME="${2:-}"
        shift 2
        ;;
      --pubkey-file)
        PUBKEY_FILE="${2:-}"
        shift 2
        ;;
      --disable-root-login)
        DISABLE_ROOT_LOGIN="true"
        shift
        ;;
      *)
        die "Unknown argument: $1"
        ;;
    esac
  done
}

validate_pubkey_file() {
  [ -f "$PUBKEY_FILE" ] || die "Public key file not found: $PUBKEY_FILE"
  [ -s "$PUBKEY_FILE" ] || die "Public key file is empty: $PUBKEY_FILE"

  local key
  key="$(head -n 1 "$PUBKEY_FILE")"

  case "$key" in
    ssh-ed25519\ *|ssh-rsa\ *|ecdsa-sha2-nistp256\ *|ecdsa-sha2-nistp384\ *|ecdsa-sha2-nistp521\ *)
      ;;
    *)
      die "Public key in $PUBKEY_FILE does not look like a valid SSH public key"
      ;;
  esac
}

install_base_packages() {
  log "Updating package index"
  apt update

  log "Installing base packages"
  DEBIAN_FRONTEND=noninteractive apt install -y \
    sudo \
    zsh \
    git \
    curl \
    wget \
    unzip \
    fzf \
    bat
}

create_user_if_needed() {
  if id "$USERNAME" >/dev/null 2>&1; then
    log "User already exists: $USERNAME"
  else
    log "Creating user: $USERNAME"
    useradd -m -s /usr/bin/zsh "$USERNAME"
  fi
}

configure_sudo_nopasswd() {
  local sudoers_file="/etc/sudoers.d/$USERNAME"

  log "Configuring passwordless sudo for $USERNAME"
  printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$USERNAME" > "$sudoers_file"
  chmod 440 "$sudoers_file"

  visudo -cf /etc/sudoers >/dev/null || die "sudoers validation failed"
}

configure_ssh_key() {
  local user_home ssh_dir authorized_keys key_line
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  ssh_dir="$user_home/.ssh"
  authorized_keys="$ssh_dir/authorized_keys"
  key_line="$(head -n 1 "$PUBKEY_FILE")"

  log "Configuring SSH key for $USERNAME"
  mkdir -p "$ssh_dir"
  chmod 700 "$ssh_dir"
  touch "$authorized_keys"

  if ! grep -Fqx "$key_line" "$authorized_keys"; then
    printf '%s\n' "$key_line" >> "$authorized_keys"
  else
    log "SSH key already present in authorized_keys"
  fi

  chmod 600 "$authorized_keys"
  chown -R "$USERNAME:$USERNAME" "$ssh_dir"
}

install_oh_my_zsh() {
  local user_home zshrc
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  zshrc="$user_home/.zshrc"

  if [ ! -d "$user_home/.oh-my-zsh" ]; then
    log "Installing Oh My Zsh"
    sudo -u "$USERNAME" env RUNZSH=no CHSH=no KEEP_ZSHRC=yes \
      sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
  else
    log "Oh My Zsh already installed"
  fi

  [ -f "$zshrc" ] || touch "$zshrc"
  chown "$USERNAME:$USERNAME" "$zshrc"
}

install_powerlevel10k() {
  local user_home zsh_custom theme_dir
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  zsh_custom="${user_home}/.oh-my-zsh/custom"
  theme_dir="${zsh_custom}/themes/powerlevel10k"

  if [ ! -d "$theme_dir" ]; then
    log "Installing Powerlevel10k"
    sudo -u "$USERNAME" git clone --depth=1 \
      https://github.com/romkatv/powerlevel10k.git \
      "$theme_dir"
  else
    log "Powerlevel10k already installed"
  fi
}

install_zsh_plugins() {
  local user_home zsh_custom
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  zsh_custom="${user_home}/.oh-my-zsh/custom"

  if [ ! -d "${zsh_custom}/plugins/zsh-autosuggestions" ]; then
    log "Installing zsh-autosuggestions"
    sudo -u "$USERNAME" git clone \
      https://github.com/zsh-users/zsh-autosuggestions \
      "${zsh_custom}/plugins/zsh-autosuggestions"
  else
    log "zsh-autosuggestions already installed"
  fi

  if [ ! -d "${zsh_custom}/plugins/zsh-syntax-highlighting" ]; then
    log "Installing zsh-syntax-highlighting"
    sudo -u "$USERNAME" git clone \
      https://github.com/zsh-users/zsh-syntax-highlighting.git \
      "${zsh_custom}/plugins/zsh-syntax-highlighting"
  else
    log "zsh-syntax-highlighting already installed"
  fi
}

ensure_zshrc_core() {
  local user_home zshrc
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  zshrc="$user_home/.zshrc"

  grep -q '^export ZSH=' "$zshrc" || printf 'export ZSH="$HOME/.oh-my-zsh"\n' >> "$zshrc"

  if grep -q '^ZSH_THEME=' "$zshrc"; then
    sed -i 's|^ZSH_THEME=.*|ZSH_THEME="powerlevel10k/powerlevel10k"|' "$zshrc"
  else
    printf 'ZSH_THEME="powerlevel10k/powerlevel10k"\n' >> "$zshrc"
  fi

  if grep -q '^plugins=' "$zshrc"; then
    sed -i 's|^plugins=.*|plugins=(git sudo fzf zsh-autosuggestions zsh-syntax-highlighting)|' "$zshrc"
  else
    printf 'plugins=(git sudo fzf zsh-autosuggestions zsh-syntax-highlighting)\n' >> "$zshrc"
  fi

  grep -q 'source \$ZSH/oh-my-zsh.sh' "$zshrc" || printf 'source $ZSH/oh-my-zsh.sh\n' >> "$zshrc"

  chown "$USERNAME:$USERNAME" "$zshrc"
}

write_aliases_file() {
  local user_home aliases_file
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  aliases_file="$user_home/.zsh_aliases"

  log "Writing aliases to $aliases_file"
  cat > "$aliases_file" <<'EOF'
# Basic aliases
alias c='clear'
alias cls='clear'
alias ..='cd ..'
alias ...='cd ../..'
alias h='history'
alias q='exit'

# ls / files
alias ll='ls -lah'
alias la='ls -A'
alias l='ls'

# git
alias gs='git status'
alias ga='git add'
alias gc='git commit -m'
alias gp='git push'
alias gl='git log --oneline --graph --decorate --all'
alias gd='git diff'
alias gb='git branch'
alias gco='git checkout'

# docker
alias d='docker'
alias dc='docker compose'
alias dps='docker ps'
alias di='docker images'
alias dlog='docker logs -f'
alias dex='docker exec -it'
EOF

  chown "$USERNAME:$USERNAME" "$aliases_file"
  chmod 644 "$aliases_file"
}

ensure_aliases_loaded() {
  local user_home zshrc
  user_home="$(getent passwd "$USERNAME" | cut -d: -f6)"
  zshrc="$user_home/.zshrc"

  if ! grep -Fqx '[[ -f "$HOME/.zsh_aliases" ]] && source "$HOME/.zsh_aliases"' "$zshrc"; then
    printf '\n[[ -f "$HOME/.zsh_aliases" ]] && source "$HOME/.zsh_aliases"\n' >> "$zshrc"
  fi

  chown "$USERNAME:$USERNAME" "$zshrc"
}

set_user_shell() {
  log "Setting zsh as default shell for $USERNAME"
  chsh -s /usr/bin/zsh "$USERNAME"
}

configure_sshd_snippet() {
  local sshd_dir sshd_file
  sshd_dir="/etc/ssh/sshd_config.d"
  sshd_file="$sshd_dir/99-hardening.conf"

  mkdir -p "$sshd_dir"

  log "Writing SSH hardening config to $sshd_file"
  {
    printf 'PubkeyAuthentication yes\n'
    printf 'PasswordAuthentication no\n'
    printf 'KbdInteractiveAuthentication no\n'
    printf 'ChallengeResponseAuthentication no\n'
    if [ "$DISABLE_ROOT_LOGIN" = "true" ]; then
      printf 'PermitRootLogin no\n'
    fi
  } > "$sshd_file"

  chmod 644 "$sshd_file"
}

validate_and_restart_sshd() {
  log "Validating SSH configuration"
  sshd -t || die "sshd config validation failed"

  log "Restarting SSH service"
  if systemctl list-unit-files | grep -q '^ssh\.service'; then
    systemctl restart ssh
  else
    systemctl restart sshd
  fi
}

run_bootstrap() {
  [ -n "$USERNAME" ] || die "--user is required for bootstrap"
  [ -n "$PUBKEY_FILE" ] || die "--pubkey-file is required for bootstrap"

  require_cmd apt
  require_cmd useradd
  require_cmd chsh
  require_cmd curl
  require_cmd git
  require_cmd visudo
  require_cmd systemctl
  require_cmd getent
  require_cmd sshd

  validate_pubkey_file
  install_base_packages
  create_user_if_needed
  configure_sudo_nopasswd
  configure_ssh_key
  install_oh_my_zsh
  install_powerlevel10k
  install_zsh_plugins
  ensure_zshrc_core
  write_aliases_file
  ensure_aliases_loaded
  set_user_shell

  log "Bootstrap completed"
  echo "Next step:"
  echo "1. Open a NEW terminal"
  echo "2. Verify SSH login: ssh $USERNAME@your_server_ip"
  echo "3. If login works, run: $0 harden-ssh ${DISABLE_ROOT_LOGIN:+--disable-root-login}"
}

run_harden_ssh() {
  require_cmd sshd
  require_cmd systemctl

  configure_sshd_snippet
  validate_and_restart_sshd

  log "SSH hardening completed"
  echo "Password-based SSH login is now disabled"
  if [ "$DISABLE_ROOT_LOGIN" = "true" ]; then
    echo "Root SSH login is also disabled"
  fi
}

parse_args "$@"

case "$MODE" in
  bootstrap)
    run_bootstrap
    ;;
  harden-ssh)
    run_harden_ssh
    ;;
  *)
    die "Unknown mode: $MODE"
    ;;
esac
