# Manual steps

Forgejo:
- Add forgejo path in host file
- Get Forgejo Terraform user password
```bash
kubectl -n forgejo get secret forgejo-admin -o jsonpath='{.data.password}' | base64 --decode
```
- Create Forgejo Terraform user pat
- Create GitHub Pat for mirroring

Vault:
- Get the vault init keys
```bash
kubectl -n vault wait --for=jsonpath='{.status.phase}'=Running pod/vault-0 --timeout=300s

kubectl -n vault exec vault-0 -- \
  sh -c 'VAULT_ADDR=http://127.0.0.1:8200 vault status -format=json'

umask 077
kubectl -n vault exec vault-0 -- \
  vault operator init -key-shares=5 -key-threshold=3 -format=json \
  > "$HOME/vault-init.json"
chmod 600 "$HOME/vault-init.json"
```

- Unseal each pod
```bash
jq -r '.unseal_keys_b64[0]' "$HOME/vault-init.json"
jq -r '.unseal_keys_b64[1]' "$HOME/vault-init.json"
jq -r '.unseal_keys_b64[2]' "$HOME/vault-init.json"
```

Repeat each command below three time and past the one keys after the other
```bash
kubectl -n vault exec -it vault-0 -- vault operator unseal
kubectl -n vault exec -it vault-1 -- vault operator unseal
kubectl -n vault exec -it vault-2 -- vault operator unseal
```

For each of them, after you ran the command the third time the output should have
```bash
Sealed                  false
```

- Verify Vault status
```bash
kubectl -n vault get pods
kubectl -n vault exec vault-0 -- sh -c \
  'VAULT_ADDR=http://127.0.0.1:8200 vault status'
```

- Open the UI
Add vault.home.arpa in hosts file

The token is in vault-init.json (last line)

Argo CD:
- Add `argocd.home.arpa` to `/etc/hosts`

- Get the initial admin password:
```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 --decode
```
- Open `http://argocd.home.arpa`

# v2:
Passer a un cluster de tools et un cluster d’app

Ajouter un cert-manager

Mettre Forgejo, Vault, ArgoCD et le NFS sur le cluster de tools

Monter Vault en tout premier pour pouvoir mettre les secrets dessus, ensuite forgejo et argocd en dernier

Rendre les sites accessible sans le fichier hosts