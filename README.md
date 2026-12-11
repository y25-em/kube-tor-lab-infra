# Kubernetes Tor Lab Infrastructure

This repo builds a private two-cluster Kubernetes lab.

Follow the general setup in order. It assumes six Ubuntu VMs already exist.
This lab was performed in a macOS/OrbStack environment. Some steps may vary depending on your host environment.

<details>
  <summary>Expected topology</summary>

```mermaid
graph LR
  A[Tools cluster — 3 nodes]
  B[Apps cluster — 3 nodes]

  A --> v[Vault]
  A --> f[Forgejo]
  A --> a[ArgoCD]
  A --> e1[ESO]
  A --> c[cert-manager]

  B --> w[Workloads]
  B --> e2[ESO]
```

</details>

<details>
  <summary>URLs</summary>

- https://vault.tools.home.arpa
  - Default username: `root`
- https://forgejo.tools.home.arpa
  - Default username: `terraform`
- https://argocd.tools.home.arpa
  - Default username: `admin`

</details>

<details>
<summary>1. General setup — prerequisites and inventory</summary>

Run all commands from the infrastructure repository root, in the same shell.

Required tools:

- Ansible
- Python with `kubernetes` and `PyYAML`
- Helm
- kubectl
- Terraform
- OpenSSL
- `jq`
- dnsmasq or an equivalent local DNS implementation

Install these tools with your package manager. For macOS, see **macOS / OrbStack → Host tools**.

Install the Ansible collections and set the environment variables:

```bash
ansible-galaxy collection install -r ansi/requirements.yml

export ANSIBLE_ROLES_PATH="$PWD/ansi/roles"
export TOOLS_KUBECONFIG="$HOME/.kube/kubetor-lab/tools.yaml"
export APPS_KUBECONFIG="$HOME/.kube/kubetor-lab/apps.yaml"
```

The inventory expects:

- `tools-node1`, `tools-node2`, `tools-node3`
- `apps-node1`, `apps-node2`, `apps-node3`
- One API VIP and one ingress VIP per cluster

Update `ansi/inventory.ini` for your environment. The supplied inventory uses OrbStack SSH (`ansible_host=orb`, `ansible_user=ansible@<VM>`). For direct SSH, use each VM's hostname or IP and `ansible_user=ansible`. Also adapt `lab_ip`, the VIPs and `nfs_export_network` if the VM subnet changes.

Generate the Ansible key once:

```bash
umask 077
ssh-keygen -t ed25519 -a 100 \
  -f ~/.ssh/kubetor-lab_ansible_ed25519 -N ""
```

Create the `ansible` user on all six VMs, authorize the public key and allow passwordless sudo. For OrbStack, see **macOS / OrbStack → VMs and SSH access**.

Verify connectivity:

```bash
ansible -i ansi/inventory.ini k3s -m ping
```

</details>

<details>
<summary>2. General setup — private PKI</summary>

The cert-manager playbook requires these files under `~/.config/kubetor-lab/pki/`:

- `root.crt`
- `root.key.pem`
- `passphrase`
- `tools-intermediate.crt` and `tools-intermediate.key.pem`
- `apps-intermediate.crt` and `apps-intermediate.key.pem`

Restore an existing PKI if available. Otherwise, generate the root and intermediates once:

```bash
PKI="$HOME/.config/kubetor-lab/pki"
mkdir -p "$PKI"
umask 077

openssl rand -hex 32 > "$PKI/passphrase"
openssl genpkey -aes256 -pass "file:$PKI/passphrase" \
  -algorithm RSA -pkeyopt rsa_keygen_bits:4096 \
  -out "$PKI/root.key.pem"

openssl req -x509 -new \
  -key "$PKI/root.key.pem" -passin "file:$PKI/passphrase" \
  -sha256 -days 3650 -subj "/CN=Kubetor Lab Root CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:1" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -out "$PKI/root.crt"

for cluster in tools apps; do
  openssl genpkey -aes256 -pass "file:$PKI/passphrase" \
    -algorithm RSA -pkeyopt rsa_keygen_bits:4096 \
    -out "$PKI/$cluster-intermediate.key.pem"

  openssl req -new \
    -key "$PKI/$cluster-intermediate.key.pem" \
    -passin "file:$PKI/passphrase" \
    -subj "/CN=Kubetor $cluster Intermediate CA" \
    -out "$PKI/$cluster-intermediate.csr"

  cat > "$PKI/$cluster-intermediate.ext" <<EOF
[v3_intermediate_ca]
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

  openssl x509 -req -extensions v3_intermediate_ca \
    -in "$PKI/$cluster-intermediate.csr" \
    -CA "$PKI/root.crt" -CAkey "$PKI/root.key.pem" \
    -passin "file:$PKI/passphrase" -CAcreateserial \
    -out "$PKI/$cluster-intermediate.crt" \
    -days 1825 -sha256 \
    -extfile "$PKI/$cluster-intermediate.ext"
done

chmod 600 "$PKI"/*.key.pem "$PKI/passphrase"
```

Import `root.crt` into your OS/browser trust store.
For macOS, see **macOS / OrbStack → Trust the root CA**.

</details>

<details>
<summary>3. General setup — provision infrastructure</summary>

Run the following steps in order, using the environment variables from section 1.

<details>
<summary>3.1. K3s</summary>

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/k3s.yml
```

Verify both clusters:

```bash
kubectl --kubeconfig="$TOOLS_KUBECONFIG" get nodes
kubectl --kubeconfig="$APPS_KUBECONFIG" get nodes
```

</details>

<details>
<summary>3.2. NFS</summary>

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/nfs.yml
```

</details>

<details>
<summary>3.3. Network</summary>

Configure CoreDNS and the ingress VIPs in both clusters, plus wildcard DNS and
routes on the host.

For this lab's macOS/OrbStack setup, run the command in **macOS / OrbStack → DNS and routes**.

On other environments, adapt `ansi/playbooks/network.yml` before running it:
its final play unconditionally configures macOS-specific paths and routes.
Keep the cluster-side CoreDNS and Traefik configuration, and replace the host configuration with your platform's equivalent.

Wildcard DNS must resolve to the ingress VIPs from your inventory:

- `*.tools.home.arpa` → tools ingress VIP
- `*.apps.home.arpa` → apps ingress VIP

</details>

<details>
<summary>3.4. cert-manager</summary>

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/certificates.yml
```

</details>

<details>
<summary>3.5. Vault</summary>

**Prepare the remote node once:** the Vault playbook runs on `tools-node1`, not on the local host. Its Kubernetes and Helm tasks require `python3-kubernetes` and Helm 3 on that VM, even if both are already installed locally.

Run these commands from the infrastructure repository root before the first Vault deployment, or after rebuilding the VM:

```bash
ansible -i ansi/inventory.ini tools-node1 -b \
  -m ansible.builtin.apt \
  -a 'name=python3-kubernetes state=present update_cache=yes'

ansible -i ansi/inventory.ini tools-node1 -b \
  -m ansible.builtin.shell \
  -a 'bash -o pipefail -c "curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash"'
```

The second command downloads and executes the Helm installer as root on the VM.
Review the script first if needed.

**Fresh installation only:** create the bootstrap passphrase and remove any stale bootstrap file. When restoring existing Vault data, retain both files.

```bash
umask 077
openssl rand -hex 32 > ~/.ssh/kubetor-lab-vault-bootstrap.pass
rm -f ~/.config/kubetor-lab/vault-bootstrap.yml.vault
```

Vault creates `vault/tools/apps`, recovery material and a limited automation token.
The initial root token is revoked.

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/vault.yml
```

Retrieve the Vault `root` user's password:

```bash
ansible-vault view ~/.config/kubetor-lab/vault-bootstrap.yml.vault \
  --vault-password-file ~/.ssh/kubetor-lab-vault-bootstrap.pass |
python3 -c 'import json,sys; print(json.load(sys.stdin)["admin_password"])'
```

Retrieve the Vault automation token:

```bash
ansible-vault view ~/.config/kubetor-lab/vault-bootstrap.yml.vault \
  --vault-password-file ~/.ssh/kubetor-lab-vault-bootstrap.pass |
python3 -c 'import json,sys; print(json.load(sys.stdin)["automation_token"])'
```

</details>

<details>
<summary>3.6. Forgejo and Terraform repos</summary>

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/forgejo.yml
```

Retrieve the Forgejo `terraform` user's password:

```bash
kubectl --kubeconfig "$TOOLS_KUBECONFIG" \
  -n forgejo get secret forgejo-admin \
  -o jsonpath='{.data.password}' | base64 --decode
```

Prepare the external variables and state directories:

```bash
mkdir -p \
  ~/.config/kubetor-lab/terraform/primary \
  ~/.config/kubetor-lab/terraform/mirrors \
  ~/.config/kubetor-lab/terraform/states/primary \
  ~/.config/kubetor-lab/terraform/states/mirrors \
  ~/.config/kubetor-lab/terraform/plans
cp terra/terraform.tfvars.example \
  ~/.config/kubetor-lab/terraform/primary/terraform.tfvars
cp terra/push-mirrors/terraform.tfvars.example \
  ~/.config/kubetor-lab/terraform/mirrors/terraform.tfvars
```

Get the Forgejo PAT from Vault and paste it into the external `terraform.tfvars` files. Review the other variables before proceeding. 
The mirrors configuration is only needed if you use GitHub mirrors.

Initialize Terraform and create a plan:

```bash
terraform -chdir=terra init -reconfigure
terraform -chdir=terra plan \
  -state="$HOME/.config/kubetor-lab/terraform/states/primary/terraform.tfstate" \
  -var-file="$HOME/.config/kubetor-lab/terraform/primary/terraform.tfvars" \
  -out="$HOME/.config/kubetor-lab/terraform/plans/primary.tfplan"
```

Review and apply the saved plan:

```bash
terraform -chdir=terra apply \
  -state="$HOME/.config/kubetor-lab/terraform/states/primary/terraform.tfstate" \
  "$HOME/.config/kubetor-lab/terraform/plans/primary.tfplan"
```

</details>

<details>
<summary>3.7. ESO</summary>

`external-secrets.yml` installs ESO in both clusters with isolated Vault Kubernetes auth roles:

- Tools reads `secret/data/gitops/*`
- Apps reads `secret/data/apps/*`

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/external-secrets.yml
```

</details>

<details>
<summary>3.8. Argo CD</summary>

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/argocd.yml
```

Retrieve the Argo CD `admin` password:

```bash
kubectl --kubeconfig "$TOOLS_KUBECONFIG" -n argocd \
  get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' |
python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode())'
```

</details>

<details>
<summary>3.9. Final validation</summary>

```bash
kubectl --kubeconfig "$TOOLS_KUBECONFIG" get nodes
kubectl --kubeconfig "$APPS_KUBECONFIG" get nodes

kubectl --kubeconfig "$TOOLS_KUBECONFIG" -n vault get pods
kubectl --kubeconfig "$TOOLS_KUBECONFIG" get clustersecretstore vault-tools
kubectl --kubeconfig "$APPS_KUBECONFIG" get clustersecretstore vault-apps
kubectl --kubeconfig "$TOOLS_KUBECONFIG" -n argocd get applications

curl --cacert "$HOME/.config/kubetor-lab/pki/root.crt" \
  https://vault.tools.home.arpa/v1/sys/health
curl --cacert "$HOME/.config/kubetor-lab/pki/root.crt" \
  https://forgejo.tools.home.arpa/api/v1/version
curl --cacert "$HOME/.config/kubetor-lab/pki/root.crt" \
  https://argocd.tools.home.arpa/
```

</details>

</details>

<details>
<summary>External state to retain</summary>

Keep these files outside Git and back them up if needed:

| Item | Location |
|---|---|
| Ansible key | `~/.ssh/kubetor-lab_ansible_ed25519` |
| Vault passphrase | `~/.ssh/kubetor-lab-vault-bootstrap.pass` |
| Vault bootstrap | `~/.config/kubetor-lab/vault-bootstrap.yml.vault` |
| Private PKI | `~/.config/kubetor-lab/pki/` |
| Kubeconfigs | `~/.kube/kubetor-lab/tools.yaml`, `~/.kube/kubetor-lab/apps.yaml` |
| Terraform state | `~/.config/kubetor-lab/terraform/states/{primary,mirrors}/` |
| Terraform plans/variables | `~/.config/kubetor-lab/terraform/{plans,primary,mirrors}/` |

</details>

<details>
<summary>macOS / OrbStack — environment-specific setup</summary>

These steps are specific to this lab's host and VMs, not general Kubernetes requirements. Prepare the tools and VMs before the general setup; configure certificate trust after section 2, and DNS/routes at step 3.3.

<details>
<summary>Host tools</summary>

```bash
brew install ansible helm kubernetes-cli terraform jq dnsmasq openssl
python3 -m pip install --user kubernetes PyYAML
```

</details>

<details>
<summary>VMs and SSH access</summary>

Create the six Ubuntu VMs with the `ansible` user:

```bash
orbctl create -a arm64 --memory 5G --cpus 2 --disk 64G ubuntu:24.04 --user ansible tools-node1
orbctl create -a arm64 --memory 5G --cpus 2 --disk 64G ubuntu:24.04 --user ansible tools-node2
orbctl create -a arm64 --memory 5G --cpus 2 --disk 64G ubuntu:24.04 --user ansible tools-node3
orbctl create -a arm64 --memory 4G --cpus 2 --disk 64G ubuntu:24.04 --user ansible apps-node1
orbctl create -a arm64 --memory 4G --cpus 2 --disk 64G ubuntu:24.04 --user ansible apps-node2
orbctl create -a arm64 --memory 4G --cpus 1 --disk 64G ubuntu:24.04 --user ansible apps-node3
```

After generating the Ansible key in section 1, install its public key on each VM.
This replaces each VM's `authorized_keys` file:

```bash
PUBKEY="$(cat ~/.ssh/kubetor-lab_ansible_ed25519.pub)"

for machine in tools-node1 tools-node2 tools-node3 apps-node1 apps-node2 apps-node3; do
  echo "[$machine]"

  orbctl run -m "$machine" -u ansible sudo install -d -m 700 -o ansible -g ansible /home/ansible/.ssh

  printf '%s\n' "$PUBKEY" |
    orbctl run -m "$machine" -u ansible sudo tee /home/ansible/.ssh/authorized_keys >/dev/null

  orbctl run -m "$machine" -u ansible sudo chown ansible:ansible /home/ansible/.ssh/authorized_keys
  orbctl run -m "$machine" -u ansible sudo chmod 600 /home/ansible/.ssh/authorized_keys
done
```

Return to section 1 to verify Ansible connectivity.

</details>

<details>
<summary>Trust the root CA</summary>

After restoring or generating the PKI in section 2:

```bash
security add-trusted-cert -d -r trustRoot \
  -k "$HOME/Library/Keychains/login.keychain-db" \
  "$HOME/.config/kubetor-lab/pki/root.crt"
```

</details>

<details>
<summary>DNS and routes</summary>

Run this at step 3.3, after K3s and NFS. The playbook configures CoreDNS and
Traefik in both clusters, plus dnsmasq, `/etc/resolver/home.arpa` and macOS routes.
It requires administrator access.

The supplied configuration uses:

- Tools ingress: `192.168.139.242`
- Apps ingress: `192.168.139.244`
- OrbStack gateway: `192.168.139.1`
- Homebrew prefix: `/opt/homebrew`

Adapt the inventory and playbook if your environment differs.

```bash
ansible-playbook -i ansi/inventory.ini ansi/playbooks/network.yml -K
```

Continue with step 3.4.

</details>

<details>
<summary>Cleanup — delete all six VMs</summary>

```bash
for machine in tools-node1 tools-node2 tools-node3 apps-node1 apps-node2 apps-node3; do
  orbctl delete --force "$machine"
done
```

</details>

</details>

<details>
<summary>Local cleanup — remove lab files</summary>

**This resets local files only, not the running infrastructure.** The VMs, K3s clusters, workloads, remote repositories and persistent data remain unchanged.
No `terraform destroy`, K3s uninstall or VM deletion is performed.

**Back up anything you may need before continuing.** Deleting the Vault bootstrap and passphrase can make recovery impossible. Deleting Terraform state does not delete its resources: managing them again requires restoring the state or importing them. A new PKI or SSH key will not automatically replace the ones used by the VMs.

The cleanup removes:

| Local files | Location |
|---|---|
| PKI, Vault bootstrap, Terraform variables/plans/state | `~/.config/kubetor-lab/` |
| Lab kubeconfigs | `~/.kube/kubetor-lab/` |
| Ansible private/public key | `~/.ssh/kubetor-lab_ansible_ed25519`, `~/.ssh/kubetor-lab_ansible_ed25519.pub` |
| Vault bootstrap passphrase | `~/.ssh/kubetor-lab-vault-bootstrap.pass` |
| Terraform initialization caches | `terra/.terraform/`, `terra/push-mirrors/.terraform/` |
| Repository-local Ansible caches and old kubeconfigs | `ansi/.ansible/`, `ansi/.ansible_facts/`, `ansi/kubeconfigs/` |

It also removes the conventional repository-local Terraform state, plan and variables files listed in the command below, if present. If you used custom locations or filenames, review and clean those separately.

Run from the infrastructure repository root, with no Ansible or Terraform operation in progress:

```bash
rm -rf -- \
  ~/.config/kubetor-lab \
  ~/.kube/kubetor-lab \
  terra/.terraform \
  terra/push-mirrors/.terraform \
  ansi/.ansible \
  ansi/.ansible_facts \
  ansi/kubeconfigs

rm -f -- \
  ~/.ssh/kubetor-lab_ansible_ed25519 \
  ~/.ssh/kubetor-lab_ansible_ed25519.pub \
  ~/.ssh/kubetor-lab-vault-bootstrap.pass \
  terra/terraform.tfstate \
  terra/terraform.tfstate.backup \
  terra/terraform.tfvars \
  terra/terraform.tfvars.json \
  terra/primary.tfplan \
  terra/push-mirrors/terraform.tfstate \
  terra/push-mirrors/terraform.tfstate.backup \
  terra/push-mirrors/terraform.tfvars \
  terra/push-mirrors/terraform.tfvars.json \
  terra/push-mirrors/mirrors.tfplan
```

Clear lab-related variables in the current shell as well:

```bash
unset ANSIBLE_ROLES_PATH TOOLS_KUBECONFIG APPS_KUBECONFIG
unset VAULT_ADDR VAULT_CACERT VAULT_TOKEN
unset TF_VAR_forgejo_api_token TF_VAR_forgejo_host PKI PUBKEY
```

Source files, `ansi/inventory.ini`, Terraform lock files, installed tools and global SSH/Kubernetes configuration are preserved.

On macOS, the trusted root CA, dnsmasq configuration, `/etc/resolver/home.arpa` and host routes also remain. If you no longer need them, remove only this lab's CA through Keychain Access and review the DNS/routes configured in the OrbStack section.

</details>
