# Ansible: deploy Task Manager to EC2 (Phase 2)

Jenkins runs this after the Terraform stages:

1. **AWS: Deploy App (Ansible)**: reads the instance ID and public IP from
   `terraform output`, then runs `deploy.yml` over SSH.
2. **AWS: Verify Public App**: `http://<public-ip>:8080/` must return 200 and
   `/api/tasks` must return 401 (no login), proving nginx → API → auth works.

The playbook (idempotent, safe to re-run):
- waits for SSH and cloud-init, adds a 1 GiB swap file (t3.micro has 1 GiB RAM)
- installs `docker.io` + `docker-compose-v2` (Compose ≥ 2.24.4 is checked)
- copies `docker-compose.yml`, `docker-compose.ec2.yml` and `database/init.sql`
  to `/opt/taskmanager`
- writes `/opt/taskmanager/.env` (mode 600, never logged) from the Jenkins
  secret, adding `CLIENT_URL=http://<public-ip>:8080`, `APP_PORT`,
  `DOCKERHUB_NAMESPACE` and `IMAGE_TAG`
- `docker compose pull` + `up -d` (images `vivushan/taskmanager-{client,server}`;
  nothing is built on the server), waits until all 3 containers are healthy,
  removes unused images

Only port 8080 is published. MySQL (3306) and the API (5000) stay inside Docker.
MySQL data persists in the `taskmanager_mysql_data` volume.

**Demo data:** `database/seed.sql` creates `admin`/`leader`/`member` with the
password `Test@1234`, which is public in this repo. On EC2 it is **disabled**
(`SEED_DEMO_DATA = 'false'` in the Jenkinsfile). If you enable it for a demo,
it only applies when the MySQL volume is first created. Change those passwords
immediately.

## One-time setup

### 1. Allow SSH from the Jenkins PC (laptop, PowerShell)
```powershell
$env:AWS_PROFILE = "task-manager"
aws ec2 authorize-security-group-ingress --region ap-southeast-2 `
  --group-id sg-093a130a2af2c8121 --protocol tcp --port 22 --cidr 192.248.50.253/32
```
`sg-093a130a2af2c8121` is used only by the Task Manager instance. Port 8080 is
already open to everyone.

### 2. Create a deploy key on the university PC (private key never leaves it)
```bash
ssh-keygen -t ed25519 -N "" -C "jenkins-taskmanager-deploy" -f ~/.ssh/taskmanager-deploy
```

### 3. Install the public key on the instance (university PC)
Uses EC2 Instance Connect to push a 60-second temporary key, then adds the deploy
key permanently. No `.pem` file needs to be copied anywhere.
```bash
aws login --remote --profile tm-admin --region ap-southeast-2

aws ec2-instance-connect send-ssh-public-key --profile tm-admin --region ap-southeast-2 \
  --instance-id i-0f979c06d314dbd3e --instance-os-user ubuntu \
  --ssh-public-key file://$HOME/.ssh/taskmanager-deploy.pub

```
Within 60 seconds, add the key permanently:
```bash
PUB="$(cat ~/.ssh/taskmanager-deploy.pub)"
ssh -i ~/.ssh/taskmanager-deploy -o StrictHostKeyChecking=accept-new ubuntu@32.237.94.75 \
  "install -d -m 700 ~/.ssh; touch ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys; grep -qxF '$PUB' ~/.ssh/authorized_keys || echo '$PUB' >> ~/.ssh/authorized_keys"
aws logout --profile tm-admin
```
Test (after 60 s the temporary key has expired, so this proves the permanent one):
```bash
ssh -i ~/.ssh/taskmanager-deploy ubuntu@32.237.94.75 'hostname; uptime'
```
If Instance Connect is not available, add the public key from the laptop instead:
temporarily allow your laptop IP on port 22 and SSH with `taskmanagement.pem`.

### 4. Jenkins credential: SSH key
*Manage Jenkins → Credentials → Global → Add Credentials*
- Kind: **SSH Username with private key**
- ID: **`task-manager-ec2-ssh`**
- Username: **`ubuntu`**
- Private key: *Enter directly* → paste the content of `~/.ssh/taskmanager-deploy`
  (copy it on the university PC: `cat ~/.ssh/taskmanager-deploy`)

### 5. Jenkins credential: production .env
Generate strong values on the university PC (never reuse the lab PC passwords):
```bash
umask 077
cat > ~/taskmanager-ec2.env <<EOF
MYSQL_ROOT_PASSWORD=$(openssl rand -hex 24)
DB_NAME=app_db
DB_USER=app_user
DB_PASSWORD=$(openssl rand -hex 24)
JWT_SECRET=$(openssl rand -hex 48)
JWT_EXPIRES_IN=1d
RESET_TOKEN_EXPIRES_MINUTES=30
MAILTRAP_API_TOKEN=
MAILTRAP_SENDER_EMAIL=hello@demomailtrap.co
MAILTRAP_SENDER_NAME=No Reply
EOF
```
`DB_NAME` must stay `app_db` (`database/init.sql` uses it). Add your Mailtrap
token if password-reset emails should work. `CLIENT_URL` and `APP_PORT` are set
by Ansible.

*Add Credentials* → Kind **Secret file**, ID **`task-manager-ec2-env`**, file
`~/taskmanager-ec2.env`. Then delete it: `shred -u ~/taskmanager-ec2.env`.

**Do not change `MYSQL_ROOT_PASSWORD`, `DB_USER` or `DB_PASSWORD` after the
first deployment.** MySQL only reads them when its volume is created. Changing
them later breaks the login (see Troubleshooting).

### 6. Optional dry test from the university PC
```bash
cd ~/jenkins-agent/workspace/taskmanager-ci/ansible   # after the push/checkout
ANSIBLE_CONFIG=$PWD/ansible.cfg ansible all -i "32.237.94.75," -u ubuntu \
  --private-key ~/.ssh/taskmanager-deploy -m ping
```
Expect `"ping": "pong"`.

## Checking the deployment
```bash
ssh -i ~/.ssh/taskmanager-deploy ubuntu@<public-ip>
cd /opt/taskmanager
sudo docker compose -p taskmanager -f docker-compose.yml -f docker-compose.ec2.yml ps
sudo docker compose -p taskmanager -f docker-compose.yml -f docker-compose.ec2.yml logs --tail 50 server
free -m; df -h /
```
Browser: `http://<public-ip>:8080`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `UNREACHABLE` / SSH timeout | Security group lacks `192.248.50.253/32` on 22, the instance is stopped, or the university PC's public IP changed (`curl -s https://checkip.amazonaws.com`). |
| `Permission denied (publickey)` | Deploy public key not in `~ubuntu/.ssh/authorized_keys`, or the Jenkins credential holds a different private key. |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | A new instance reused the IP. Verify it is yours, then `ssh-keygen -R <ip>` on the university PC. |
| `no valid public IP in Terraform outputs` | Instance stopped. Start it; the next build deploys to the new IP and updates `CLIENT_URL`. |
| Python / module errors on the instance | ansible-core 2.16 is older than Ubuntu 26.04's Python. Upgrade on the university PC: `pip install --user "ansible-core>=2.19"`. |
| `docker-compose-v2` not found | Package missing for this Ubuntu release: install Docker from Docker's apt repository instead. |
| Containers not healthy | The task prints `ps` and logs. `free -m` for memory; MySQL's first start takes 1–2 minutes. |
| `Access denied for user 'app_user'` | DB passwords changed after the volume was created. Restore the old values, or (deletes all data) `sudo docker compose ... down -v` and redeploy. |
| Frontend 200 but API not 401 | Server container unhealthy. Check `logs server`. |
