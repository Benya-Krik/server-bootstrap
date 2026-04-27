# Ubuntu/Debian bootstrap for a new server

## Modes

* **bootstrap**
  Create user, add sudo, install zsh/oh-my-zsh/plvl10k, add aliases, add SSH key

* **harden-ssh**
  Disable password authentication and optionally disable root login

## Examples

```bash
sudo bash init-server.sh bootstrap --user benyakrik --pubkey-file /root/benya.pub
```

```bash
sudo bash init-server.sh harden-ssh --disable-root-login
```

## Recommended flow

1. Run `bootstrap`
2. Open a new terminal and check SSH login with key
3. Run `harden-ssh`
