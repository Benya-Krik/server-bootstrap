# Ubuntu/Debian bootstrap for a new server
#
# Modes:
#   bootstrap   - create user, add sudo, install zsh/oh-my-zsh/p10k, add aliases, add SSH key
#   harden-ssh  - disable password auth and optionally root login
#
# Examples:
#   sudo bash init-server.sh bootstrap --user benyakrik --pubkey-file /root/benya.pub
#   sudo bash init-server.sh harden-ssh --disable-root-login
#
# Recommended flow:
#   1. Run bootstrap
#   2. Open a new terminal and check SSH login with key
#   3. Run harden-ssh
