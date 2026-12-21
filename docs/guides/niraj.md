# Guide for Niraj (`shaikhniraj`): lead (chart, CI, EKS, access for Mueen, failover, reviews)

This is your own task list. It also lists what the teammates wait for from you, with dates, because the guides of Sachin, Mahi and Mueen depend on them.

The code and commands were checked on 21 December against the official documentation; the Terraform passes `terraform validate` and the chart parts pass `helm template`. Nothing was run in a real cloud account, so read every plan before you apply it. The items still marked **to verify** say exactly what to check.

Scope before 30 December: **phase 1 only** (backup and restore). Replication, active-active and the DR strategy script come after the submission (section 10).

Run every command from the **root folder of the repository**, in PowerShell. Keep the quotes in arguments such as `"-target=module.eks"`: without them PowerShell splits the argument at the dot.

## 1. Do these first (21 December): unblock the team

1. **Create the state keys** as in [state-access.md](../state-access.md), Part 1, and send them **privately** with the state bucket name. Each person has one key (`azure/terraform.tfstate`, `gcp/terraform.tfstate`, `ops/terraform.tfstate`).
2. **`.gitignore`**: add these patterns in one small pull request, merged today. The other guides tell people not to create secret files before it is on `main`:

   ```
   *.local.yaml
   *-key.json
   rclone.conf
   kubeconfig*
   *.pem
   tfplan
   local/vault/secrets.json
   local-backups/
   ```

   (`*.tfvars` and `.env.*` are already ignored.) Test it; each must print a rule:

   ```powershell
   git check-ignore -v secrets.azure.local.yaml
   git check-ignore -v local/vault/secrets.json
   ```
3. **Fix the container name in the chart.** On `feat/helm-chart`, `charts/cloudcart/templates/orders-service.yaml` has `- name: -service`. Kubernetes refuses a name that starts with `-`, so **every install fails**, although `helm lint` and `helm template` pass. Change it to `- name: orders-service`.
4. **Message the team** with the decisions in section 2, and tell them: each person destroys their own cluster at the end of every work session.
5. **Start buying the domain** on 23 December at the latest (needed on 25 December; DNS takes time). The other open point of the team plan is closed: the four GHCR packages are public (checked on 21 Dec without a login).
6. **Access for Mueen** (section 6a): ready by 24 Dec.

## 2. Decisions the guides use

| Decision | Used by |
|---|---|
| Helm release `cloudcart` in namespace `cloudcart`; install with `values-<cloud>.yaml` and the git-ignored `secrets.<cloud>.local.yaml` | all |
| Values keys, as they are in the chart: `cloud.name`, `cloud.region`, `web.replicas`, `catalog.replicas`, `orders.replicas`, `orders.readOnly`, `worker.replicas`, `secrets.*`. **Do not rename them** | Sachin, Mahi |
| Takeover of a standby: `helm upgrade ... --reuse-values --set orders.readOnly=false` | Sachin, Mahi, Mueen |
| kubectl context names: `cloudcart-aws`, `cloudcart-azure` (Mueen: `cloudcart-azure-admin`), `cloudcart-gcp`. They hide account and project IDs | all |
| Postgres Service `postgres`, pod label `app=postgres`, secret `cloudcart-db` with key `POSTGRES_PASSWORD`; Deployments `catalog-service`, `orders-service`, `order-worker`, `web` | Mueen |
| The backup CronJob is applied to AWS **only**, by hand, from `k8s/platform/backup/` | Mueen |
| Sachin and Mahi each have one Terraform folder and one state (budget plus cluster); the cluster is destroyed with `-target`, so the budget survives | Sachin, Mahi |
| Mueen owns the three backup buckets in `infra/live/ops/` | all |
| You, Sachin and Mahi each destroy your own cluster after every session. No scheduled destroy | all |
| Vault in dev mode in Docker, one per person | Mueen |
| Health check and site check use `/api/products/categories` (section 7 says why) | Mueen (site check), you (Route 53) |

## 3. What the teammates wait for

| Needed | For | By |
|---|---|---|
| `.gitignore` patterns, state keys | everyone | 21 Dec |
| Chart on `main`, with the container name fixed | Sachin, Mahi, Mueen | 22 Dec |
| Access for Mueen: the user `mueen-ops` and the boundary policy (section 6a) | Mueen | 24 Dec |
| EKS with the app installed, and the EKS access entry for Mueen | Mueen | 24 Dec |
| Routing with a public address (section 4) | Sachin, Mahi, Mueen | 25 Dec |
| Scrape annotations | Mueen | 25 Dec |
| Postgres as a StatefulSet on a volume | everyone (restore tests) | 25-26 Dec |
| Domain and Route 53 | failover test | 25-26 Dec |

## 4. Task 1: finish the Helm chart (21-26 Dec)

### Goal and why it matters

Everything else installs this chart. Without the merge nobody can deploy; without routing no smoke test passes; without the volume a restore is lost when the pod restarts.

Branch `feat/helm-chart` (exists). Merge the first round by 22 Dec: all services, the fixed container name, and routing if it is ready. Do the annotations and the StatefulSet in a second small pull request (25-26 Dec).

### Steps

1. **Routing: Traefik in the chart.** `charts/cloudcart/templates/traefik.yaml` holds a Deployment, a Service and a ConfigMap with the routing rules, the same rules as `local/traefik.yml`. Traefik reads them from a file, so the cluster needs **no** `Ingress`, no Gateway API and no second Traefik installation. What the other guides rely on:

   | What | Value |
   |---|---|
   | Service | `traefik`, port 80, sent to port 8000 of the pod: the only public address of a cluster |
   | `traefik.serviceType` | `LoadBalancer` by default; `ClusterIP` on kind |
   | Paths | `/api/products...` to the catalogue, `/api/orders...` and `/api/info` to orders, everything else to the website |
   | Traefik's own health | `/ping` on port 8080, only for Kubernetes; it is **not** reachable from outside |

   Commit the file together with the `traefik:` block in `values.yaml`, and render it once (use the password file of step 5):

   ```powershell
   helm template cloudcart charts/cloudcart -f secrets.test.local.yaml --show-only templates/traefik.yaml
   ```

   When a path changes, change it in both places: here and in `local/traefik.yml`.

2. **Scrape annotations.** In the pod template (`spec.template.metadata`, next to `labels`) of `catalog-service.yaml` and `orders-service.yaml`:

   ```yaml
   annotations:
     prometheus.io/scrape: "true"
     prometheus.io/port: "8000" # order-worker.yaml: "9100"
     prometheus.io/path: /metrics
   ```

3. **Postgres on a volume.** In `postgres.yaml`, keep the ConfigMap and the Service, and replace the Deployment by:

   ```yaml
   apiVersion: apps/v1
   kind: StatefulSet
   metadata:
     name: postgres
   spec:
     serviceName: postgres
     replicas: 1 # only one database
     selector:
       matchLabels:
         app: postgres
     template:
       metadata:
         labels:
           app: postgres
       spec:
         containers:
           - name: postgres
             image: postgres:16-alpine
             env:
               - name: POSTGRES_DB
                 value: cloudcart
               - name: POSTGRES_USER
                 value: postgres
               # A sub-folder: a new disk has a "lost+found" folder, and Postgres wants an empty one.
               - name: PGDATA
                 value: /var/lib/postgresql/data/pgdata
             envFrom: # load every key of the Secret as a variable
               - secretRef:
                   name: cloudcart-db
             ports:
               - containerPort: 5432
             readinessProbe: # ready only when the database accepts connections
               exec:
                 command: ["pg_isready", "-h", "127.0.0.1", "-U", "postgres", "-d", "cloudcart"]
             volumeMounts:
               - name: init # scripts here run on first start
                 mountPath: /docker-entrypoint-initdb.d
               - name: data
                 mountPath: /var/lib/postgresql/data
         volumes:
           - name: init
             configMap:
               name: postgres-init
     volumeClaimTemplates: # one disk, kept when the pod is deleted
       - metadata:
           name: data
         spec:
           accessModes: ["ReadWriteOnce"]
           resources:
             requests:
               storage: 10Gi # the smallest size that all three clouds accept
   ```

   A running installation cannot be upgraded to this: uninstall it and install again. The simplest way is to merge this between two sessions, because every session starts with a new cluster. If AWS is up, Mueen first takes a last backup and deletes the CronJob, then you reinstall (`helm uninstall cloudcart -n cloudcart --kube-context cloudcart-aws`, `aws-up.ps1`), then Mueen restores and starts the CronJob again (operations.md, "Order after every EKS restart"), and you put the new address in `infra/live/dns`. Tell the team when it is merged.

4. `charts/cloudcart/values-aws.yaml`:

   ```yaml
   # AWS runs the shop: two copies of each service, orders open.
   web:
     replicas: 2
   catalog:
     replicas: 2
   orders:
     replicas: 2
     readOnly: false
   worker:
     replicas: 1
   cloud:
     name: aws
     region: us-east-1
   ```

5. **Test on kind.** Make a password file, install, run the smoke test:

   ```powershell
   function New-Password { -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 24 | ForEach-Object { [char]$_ }) }
   @"
   secrets:
     postgresPassword: "$(New-Password)"
     catalogDbPassword: "$(New-Password)"
     ordersDbPassword: "$(New-Password)"
   "@ | Set-Content -Path secrets.test.local.yaml
   git check-ignore -v secrets.test.local.yaml
   ```

   ```powershell
   kind create cluster --name cloudcart-test
   helm lint charts/cloudcart -f secrets.test.local.yaml
   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace --kube-context kind-cloudcart-test -f secrets.test.local.yaml --set traefik.serviceType=ClusterIP --wait --timeout 10m
   kubectl --context kind-cloudcart-test get pods -n cloudcart
   kubectl --context kind-cloudcart-test -n cloudcart port-forward svc/traefik 8080:80
   ```

   (The `--set` is only for kind: it has no load balancers, so `--wait` would never end.) Leave the last command running. In a second window:

   ```powershell
   python scripts/smoke_test.py http://localhost:8080
   ```

### Check that it is done

- All pods `Running`, migration Jobs `Completed`, and the smoke test ends with `All checks passed.`
- After the StatefulSet: `kubectl --context kind-cloudcart-test -n cloudcart delete pod postgres-0`, wait until it is back, and `python scripts/smoke_test.py http://localhost:8080` still passes. `kubectl --context kind-cloudcart-test get pvc -n cloudcart` shows `Bound`.

### Common errors and fixes

| Error | Fix |
|---|---|
| `Invalid value: "-service"` | Section 1, step 3 |
| `ImagePullBackOff` | The `tag` has no image: use the ID of a commit on `main` that `app-ci` has built |
| `set secrets.postgresPassword` | The `-f secrets...local.yaml` file is missing |
| Install hangs until the timeout | `kubectl get pods,svc -n cloudcart`. On kind: `--set traefik.serviceType=ClusterIP` is missing. In the cloud: a pod is not ready |
| `updates to statefulset spec ... are forbidden`, or a second Postgres | You upgraded instead of reinstalling (step 3) |
| Postgres pod `Pending` with a PVC | No default storage class (EKS: section 6b, step 3) |
| 404 from every path | Traefik has not loaded its rules: `kubectl logs deploy/traefik -n cloudcart`, and check the ConfigMap `traefik-config` |
| 503 for one path | Traefik asks each API service for `/readyz` every 5 seconds and stops using it when that fails: look at the pods of that service |

### Cost and clean-up

0. `kind delete cluster --name cloudcart-test`.

### Pull request checklist

- [ ] `helm lint` output, smoke test output, screenshot of `kubectl get pods`
- [ ] No passwords in values files
- [ ] How to run and clean up; real cost 0

## 5. Task 2: CI for the chart and for Terraform (22 Dec)

### Goal and why it matters

GitHub CI/CD is a requirement. `app-ci` already tests, builds, scans and pushes the images. Two more workflows prove on every pull request that the chart installs and that all Terraform is formatted and valid. They need no cloud credentials.

### Steps

1. Branch from an updated `main`, after the chart is merged:

   ```powershell
   git switch main
   git pull
   git switch -c feat/chart-kind-ci
   ```

2. `.github/workflows/chart-kind.yml`:

   ```yaml
   # Installs the chart on a throw-away Kubernetes cluster and runs the smoke test.
   name: chart-kind
   on:
     pull_request:
       paths: ["charts/**", "scripts/smoke_test.py", ".github/workflows/chart-kind.yml"]
   permissions:
     contents: read
   jobs:
     kind:
       runs-on: ubuntu-latest
       timeout-minutes: 20
       steps:
         - uses: actions/checkout@v7
         - uses: azure/setup-helm@v5
         - uses: helm/kind-action@v1 # creates a kind cluster
         - name: Lint the chart
           run: |
             helm lint charts/cloudcart --set secrets.postgresPassword=x --set secrets.catalogDbPassword=x --set secrets.ordersDbPassword=x
         - name: Install the chart
           run: |
             helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace \
               --set secrets.postgresPassword=ci-only-1 --set secrets.catalogDbPassword=ci-only-2 --set secrets.ordersDbPassword=ci-only-3 \
               --set traefik.serviceType=ClusterIP --wait --timeout 10m
         - name: Smoke test
           run: |
             kubectl port-forward -n cloudcart svc/traefik 8080:80 &
             sleep 5
             python3 scripts/smoke_test.py http://localhost:8080
         - name: Show what went wrong
           if: failure()
           run: |
             kubectl get pods,svc -n cloudcart
             kubectl describe pods -n cloudcart | tail -n 100
             kubectl logs -n cloudcart -l app=orders-service --tail 50
   ```

   The passwords exist only in this temporary cluster, so `--set` is acceptable here. The chart's `tag` points at images that `app-ci` built from `main`: the workflow tests the **chart**, not unmerged changes to the services.

3. Format the existing Terraform once. `infra/live/aws/main.tf` and `infra/live/bootstrap` are not in the standard format yet, so the check below would fail:

   ```powershell
   terraform fmt -recursive infra
   git diff --stat
   ```

   Only spaces may change.

4. `.github/workflows/infra-ci.yml`:

   ```yaml
   # Checks the format and the syntax of all Terraform code. Creates nothing and needs no cloud login.
   name: infra-ci
   on:
     pull_request:
       paths: ["infra/**", ".github/workflows/infra-ci.yml"]
   permissions:
     contents: read
   jobs:
     terraform:
       runs-on: ubuntu-latest
       steps:
         - uses: actions/checkout@v7
         - uses: hashicorp/setup-terraform@v4
         - name: Format
           run: terraform fmt -check -recursive infra
         - name: Validate every folder in infra/live
           run: |
             for dir in infra/live/*/; do
               echo "== $dir"
               terraform -chdir="$dir" init -backend=false -input=false
               terraform -chdir="$dir" validate
             done
   ```

### Check that it is done

The pull request shows `chart-kind` and `infra-ci`, both green. Break something on purpose (a wrong value), see it go red, then fix it.

### Common errors and fixes

| Error | Fix |
|---|---|
| `ImagePullBackOff` in CI | The chart's `tag` has no image: use a commit of `main` |
| `timed out waiting for the condition` | Read the output of the last step |
| Workflow does not start | The `paths` filter does not match your changed files. (`chart-kind` does not start for a change in `services/` only; do not make it a required check) |
| `Inconsistent dependency lock file` | Somebody did not commit `.terraform.lock.hcl` |
| `Failed to install provider ... checksums` on Linux | The lock file has only Windows checksums. Run `terraform -chdir=FOLDER providers lock "-platform=windows_amd64" "-platform=linux_amd64"` and commit it |

### Cost and clean-up

0 (public repository). Nothing to clean up.

### Pull request checklist

- [ ] Link of a green run, and of a red run you caused on purpose
- [ ] No secrets (only the throw-away values above); real cost 0

## 6. Task 3: access for Mueen, then EKS (23-24 Dec)

### 6a. Access for Mueen (AWS), by 24 Dec

Mueen creates the S3 backup bucket and a bucket-only IAM user (operations.md, task 3A) and uses `kubectl` on EKS. You give them **temporary** access and remove it after the submission.

Someone who may create IAM users and write their policies could give themselves more rights than you intended. A **permissions boundary** stops that: AWS only lets Mueen create the backup user if this limit is attached to it.

1. Save two files **outside the repository**, in `$env:USERPROFILE\cloudcart-secrets`. Replace `ACCOUNT_ID` in the second (`aws sts get-caller-identity --query Account --output text`).

   `boundary.json`, the most the backup job can ever do:

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Effect": "Allow",
         "Action": ["s3:PutObject", "s3:GetObject", "s3:ListBucket"],
         "Resource": ["arn:aws:s3:::cloudcart-backups-*", "arn:aws:s3:::cloudcart-backups-*/*"]
       }
     ]
   }
   ```

   `mueen-policy.json`, what Mueen can do:

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Sid": "BackupBucket",
         "Effect": "Allow",
         "Action": "s3:*",
         "Resource": ["arn:aws:s3:::cloudcart-backups-*", "arn:aws:s3:::cloudcart-backups-*/*"]
       },
       {
         "Sid": "CreateBackupUserOnlyWithBoundary",
         "Effect": "Allow",
         "Action": ["iam:CreateUser", "iam:PutUserPolicy"],
         "Resource": "arn:aws:iam::ACCOUNT_ID:user/cloudcart-backup-job",
         "Condition": {
           "StringEquals": { "iam:PermissionsBoundary": "arn:aws:iam::ACCOUNT_ID:policy/cloudcart-backup-boundary" }
         }
       },
       {
         "Sid": "ManageBackupUser",
         "Effect": "Allow",
         "Action": ["iam:DeleteUser", "iam:GetUser", "iam:DeleteUserPolicy", "iam:GetUserPolicy", "iam:CreateAccessKey", "iam:DeleteAccessKey", "iam:ListAccessKeys", "iam:TagUser", "iam:UntagUser", "iam:ListUserTags", "iam:ListUserPolicies", "iam:ListAttachedUserPolicies", "iam:ListGroupsForUser", "iam:ListMFADevices", "iam:ListSigningCertificates", "iam:ListSSHPublicKeys", "iam:ListServiceSpecificCredentials", "iam:GetLoginProfile"],
         "Resource": "arn:aws:iam::ACCOUNT_ID:user/cloudcart-backup-job"
       },
       {
         "Sid": "ClusterLogin",
         "Effect": "Allow",
         "Action": "eks:DescribeCluster",
         "Resource": "arn:aws:eks:us-east-1:ACCOUNT_ID:cluster/cloudcart-aws"
       }
     ]
   }
   ```

2. Create the limit, the user and its key:

   ```powershell
   aws iam create-policy --policy-name cloudcart-backup-boundary --policy-document "file://$env:USERPROFILE\cloudcart-secrets\boundary.json"
   aws iam create-user --user-name mueen-ops --tags "Key=project,Value=cloudcart"
   aws iam put-user-policy --user-name mueen-ops --policy-name ops-limited --policy-document "file://$env:USERPROFILE\cloudcart-secrets\mueen-policy.json"
   aws iam create-access-key --user-name mueen-ops
   ```

   Send the key ID and the secret to Mueen privately, never in GitHub. Mueen stores them with `aws configure --profile cloudcart-ops` and deletes the message.

3. **EKS**: put the ARN of the user (`aws iam get-user --user-name mueen-ops --query User.Arn --output text`) in `infra/live/aws/terraform.tfvars` (ignored by Git). The cluster code in 6b uses it, so the access comes back every time you recreate the cluster:

   ```hcl
   ops_principal_arn = "ARN_OF_MUEEN_OPS"
   ```

4. **Check**: Mueen runs `aws sts get-caller-identity --profile cloudcart-ops`, and once EKS is up the `kubectl` command of operations.md, task 3A, step 11.

5. **Remove on 30 Dec, only after Mueen says that their `terraform destroy` is finished** (the access key first: AWS does not delete a user that still has one):

   ```powershell
   aws iam list-access-keys --user-name mueen-ops
   aws iam delete-access-key --user-name mueen-ops --access-key-id KEY_ID
   aws iam delete-user-policy --user-name mueen-ops --policy-name ops-limited
   aws iam delete-user --user-name mueen-ops
   aws iam get-user --user-name cloudcart-backup-job
   aws iam delete-policy --policy-arn arn:aws:iam::ACCOUNT_ID:policy/cloudcart-backup-boundary
   ```

   `get-user` must answer `NoSuchEntity`: Mueen's destroy has removed the backup user.

### 6b. The EKS cluster (23-24 Dec)

Facts to respect: no NAT gateway (nodes in public subnets); Spot node group with 2 × `t3.medium`; tags come from the provider's `default_tags`; Kubernetes **1.36**. On 21 Dec, 1.35, 1.36 and 1.37 are in standard support; 1.34 is not any more, and an old version costs $0.60 an hour for the control plane instead of $0.10.

**Tested end to end on 21 December:** 35 resources created, the 11 smoke-test checks passed on the load balancer address, and `aws-down.ps1` left all lists empty. The first run still lost about 30 minutes to two one-letter typos that `terraform validate` cannot find, so copy these names exactly: `pods.eks.amazonaws.com` (with an **s**) in `eks.tf`, and `parameters:` in `gp3.yaml`. Read each file you type against this guide before you run anything that costs money.

1. Branch:

   ```powershell
   git switch main
   git pull
   git switch -c feat/aws-eks
   ```

2. `infra/live/aws/eks.tf`, next to the existing `main.tf`:

   ```hcl
   # The EKS cluster: two small Spot nodes in the public subnets.

   variable "ops_principal_arn" {
     type        = string
     default     = "" # empty: no access for operations yet
     description = "ARN of the IAM user mueen-ops (niraj.md, 6a). Set in terraform.tfvars, which Git ignores"
   }

   # Switches: choose at apply time with -var, for example -var capacity_type=ON_DEMAND.
   variable "capacity_type" {
     type        = string
     default     = "SPOT" # cheap; use ON_DEMAND if Spot capacity is refused (for example during a demo)
     description = "SPOT or ON_DEMAND for the worker nodes"
     validation {
       condition     = contains(["SPOT", "ON_DEMAND"], var.capacity_type)
       error_message = "capacity_type must be SPOT or ON_DEMAND."
     }
   }

   variable "enable_secrets_encryption" {
     type        = bool
     default     = false # switch on for the final demo: Kubernetes secrets get our own KMS key
     description = "Encrypt Kubernetes secrets with a customer-managed KMS key (about $1 a month)"
   }

   variable "enable_control_plane_logs" {
     type        = bool
     default     = false # switch on for the final demo: API and audit logs go to CloudWatch
     description = "Send control-plane logs to CloudWatch (kept 3 days)"
   }

   # ---------- the role that lets the storage driver create disks ----------
   data "aws_iam_policy_document" "ebs_csi_assume" {
     statement {
       actions = ["sts:AssumeRole", "sts:TagSession"]
       principals {
         type        = "Service"
         identifiers = ["pods.eks.amazonaws.com"] # EKS Pod Identity
       }
     }
   }

   resource "aws_iam_role" "ebs_csi" {
     name               = "cloudcart-aws-ebs-csi"
     assume_role_policy = data.aws_iam_policy_document.ebs_csi_assume.json
   }

   resource "aws_iam_role_policy_attachment" "ebs_csi" {
     role       = aws_iam_role.ebs_csi.name
     policy_arn = "arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2"
   }

   # ---------- the cluster ----------
   module "eks" {
     source  = "terraform-aws-modules/eks/aws"
     version = "~> 21.0" # 20.x does not work with AWS provider 6

     name               = "cloudcart-aws"
     kubernetes_version = "1.36" # must be in STANDARD support

     vpc_id     = module.vpc.vpc_id
     subnet_ids = module.vpc.public_subnets # no NAT gateway: nodes sit in public subnets

     endpoint_public_access                   = true
     enable_cluster_creator_admin_permissions = true # you can use kubectl without extra steps

     # Optional extras (off by default, they cost money): switched on with -var, removed again by destroy.
     create_kms_key                  = var.enable_secrets_encryption
     kms_key_deletion_window_in_days = 7 # shortest allowed, so a destroyed key is gone quickly
     encryption_config               = var.enable_secrets_encryption ? { resources = ["secrets"] } : null

     enabled_log_types                      = var.enable_control_plane_logs ? ["api", "audit", "authenticator"] : []
     create_cloudwatch_log_group            = var.enable_control_plane_logs
     cloudwatch_log_group_retention_in_days = 3

     # The module installs no default add-ons: every one must be listed.
     addons = {
       vpc-cni                = { before_compute = true } # pod network, needed before the nodes
       eks-pod-identity-agent = { before_compute = true }
       kube-proxy             = {}
       coredns                = {}
       aws-ebs-csi-driver = { # disks for Postgres
         pod_identity_association = [{
           role_arn        = aws_iam_role.ebs_csi.arn
           service_account = "ebs-csi-controller-sa"
         }]
       }
     }

     eks_managed_node_groups = {
       spot = {
         capacity_type  = var.capacity_type
         instance_types = ["t3.medium", "t3a.medium"] # two types: Spot is refused less often
         min_size       = 2
         max_size       = 2
         desired_size   = 2
       }
     }

     # kubectl access for operations. The whole cluster, because Prometheus lives in its own namespace.
     access_entries = {
       for name, arn in { ops = var.ops_principal_arn } : name => {
         principal_arn        = arn
         policy_associations = {
           admin = {
             policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
             access_scope = { type = "cluster" }
           }
         }
       } if arn != ""
     }
   }

   output "cluster_name" {
     value = module.eks.cluster_name
   }
   ```

3. `k8s/platform/storage/gp3.yaml`. EKS has no default storage class, so without this the Postgres volume stays `Pending`:

   ```yaml
   # The default kind of disk on EKS: gp3, encrypted, deleted together with its volume claim.
   apiVersion: storage.k8s.io/v1
   kind: StorageClass
   metadata:
     name: gp3
     annotations:
       storageclass.kubernetes.io/is-default-class: "true"
   provisioner: ebs.csi.aws.com
   parameters:
     type: gp3
     encrypted: "true"
   reclaimPolicy: Delete
   volumeBindingMode: WaitForFirstConsumer # create the disk in the zone of the pod
   ```

4. Read the plan before the first apply. The VPC must not change; EKS, its roles, add-ons and the node group are new:

   ```powershell
   terraform fmt -recursive infra/live/aws
   terraform -chdir=infra/live/aws init "-backend-config=bucket=BUCKET_NAME"
   terraform -chdir=infra/live/aws validate
   terraform -chdir=infra/live/aws plan
   ```

   (You use your own AWS login, so no `profile` is needed. If `init` complains about versions, add `-upgrade`.) Commit the changed `.terraform.lock.hcl`.

5. `secrets.aws.local.yaml`: make it like the test file in section 4, step 5, with this name. Keep it as long as the cluster lives: Postgres takes its passwords only on its first start.

6. `scripts/aws-up.ps1`, with the same interface as the Azure and Google scripts:

   ```powershell
   # Creates the EKS cluster and installs CloudCart.
   # Usage: .\scripts\aws-up.ps1                          (Spot nodes, the cheap default)
   #        .\scripts\aws-up.ps1 -CapacityType ON_DEMAND  (if Spot capacity is refused)
   # Exit code 0 = success. The LAST line printed is the public address (or "none").
   param(
       [string]$SecretsFile = "secrets.aws.local.yaml",     # git-ignored file with the database passwords
       [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,       # state bucket name, set in YOUR window only
       [string]$Region = "us-east-1",
       [string]$Context = "cloudcart-aws",                  # short name: the default one contains the account ID
       [ValidateSet("SPOT", "ON_DEMAND")]
       [string]$CapacityType = "SPOT"                       # SPOT is cheaper; ON_DEMAND is always available
   )
   $ErrorActionPreference = "Stop"   # stop at the first error

   # If the bucket name was not given, read it from the bootstrap stack (works on the laptop that ran bootstrap).
   if (-not $Bucket) {
       $Bucket = terraform "-chdir=infra/live/bootstrap" output -raw state_bucket 2>$null
   }
   if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }
   if (-not (Test-Path $SecretsFile)) { throw "$SecretsFile not found. Create it first (section 6b, step 5)." }

   $tf = "infra/live/aws"
   terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket"
   if ($LASTEXITCODE -ne 0) { exit 1 }
   terraform "-chdir=$tf" apply -input=false -auto-approve "-var=capacity_type=$CapacityType"
   if ($LASTEXITCODE -ne 0) { exit 1 }

   aws eks update-kubeconfig --region $Region --name cloudcart-aws --alias $Context
   if ($LASTEXITCODE -ne 0) { exit 1 }
   kubectl --context $Context apply -f k8s/platform/storage/gp3.yaml
   if ($LASTEXITCODE -ne 0) { exit 1 }

   helm upgrade --install cloudcart charts/cloudcart -n cloudcart --create-namespace --kube-context $Context `
       -f charts/cloudcart/values-aws.yaml -f $SecretsFile --wait --timeout 10m
   if ($LASTEXITCODE -ne 0) { exit 1 }

   # Wait up to 5 minutes for the public address. On AWS it is a host name, not an IP.
   $address = "none"
   for ($i = 0; $i -lt 30; $i++) {
       $found = kubectl --context $Context get svc -A -o jsonpath="{.items[?(@.spec.type=='LoadBalancer')].status.loadBalancer.ingress[0].hostname}"
       if ($found) { $address = ($found -split " ")[0]; break }
       Start-Sleep -Seconds 10
   }
   Write-Output $address
   ```

7. `scripts/aws-down.ps1`:

   ```powershell
   # Safe destroy: Kubernetes things first, then Terraform, then check for leftovers. The VPC stays (it is free).
   param(
       [string]$Bucket = $env:CLOUDCART_STATE_BUCKET,
       [string]$Region = "us-east-1",
       [string]$Context = "cloudcart-aws"
   )
   $ErrorActionPreference = "Continue"   # keep going so that we always reach the checks

   # If the bucket name was not given, read it from the bootstrap stack.
   if (-not $Bucket) {
       $Bucket = terraform "-chdir=infra/live/bootstrap" output -raw state_bucket 2>$null
   }
   if (-not $Bucket) { throw "Set CLOUDCART_STATE_BUCKET first." }

   # 1. Remove everything that makes AWS resources (load balancers, disks).
   aws eks update-kubeconfig --region $Region --name cloudcart-aws --alias $Context
   if ($LASTEXITCODE -eq 0) {
       helm uninstall cloudcart -n cloudcart --kube-context $Context --wait
       kubectl --context $Context delete pvc --all -n cloudcart --wait=true --timeout=120s
       kubectl --context $Context get svc -A -o json | ConvertFrom-Json | ForEach-Object { $_.items } |
           Where-Object { $_.spec.type -eq "LoadBalancer" } |
           ForEach-Object { kubectl --context $Context delete svc $_.metadata.name -n $_.metadata.namespace }
       Start-Sleep -Seconds 60   # give AWS time to remove the load balancer and the disk
   } else {
       Write-Warning "No cluster login: is the cluster already gone? Skipping the Kubernetes clean-up."
   }

   # 2. Destroy the cluster. -target keeps the VPC. The quotes are needed (PowerShell splits at the dot).
   $tf = "infra/live/aws"
   terraform "-chdir=$tf" init -input=false "-backend-config=bucket=$Bucket"
   terraform "-chdir=$tf" destroy "-target=module.eks" -input=false -auto-approve
   if ($LASTEXITCODE -ne 0) { Write-Warning "terraform destroy failed. Do NOT walk away: read the error."; exit 1 }

   # 3. Check for leftovers. Every list must be empty.
   Write-Output "Load balancers (classic):"
   aws elb describe-load-balancers --region $Region --query "LoadBalancerDescriptions[].LoadBalancerName" --output text
   Write-Output "Load balancers (application/network):"
   aws elbv2 describe-load-balancers --region $Region --query "LoadBalancers[].LoadBalancerName" --output text
   Write-Output "Disks:"
   aws ec2 describe-volumes --region $Region --query "Volumes[].VolumeId" --output text
   Write-Output "Elastic IPs:"
   aws ec2 describe-addresses --region $Region --query "Addresses[].AllocationId" --output text
   Write-Output "Running servers:"
   aws ec2 describe-instances --region $Region --filters "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].InstanceId" --output text
   ```

8. Run it (about 15 minutes for a new cluster), then the smoke test against the address on the last line. A new AWS address needs a few minutes until it resolves:

   ```powershell
   $env:CLOUDCART_STATE_BUCKET = "BUCKET_NAME"
   .\scripts\aws-up.ps1
   python scripts/smoke_test.py http://ADDRESS
   ```

**Every session on AWS follows this order**, because the database goes with the cluster: `aws-up.ps1`, then Mueen restores the last dump, then the CronJob and Prometheus, then re-apply `infra/live/dns` (section 7: the address is new). Before `aws-down.ps1`, tell Mueen, who takes a last dump. The steps are in operations.md, task 3, "Order after every EKS restart".

### Check that it is done

- `kubectl --context cloudcart-aws get nodes`: 2 nodes `Ready`; `get pvc -n cloudcart`: `Bound` (after the StatefulSet).
- The smoke test ends with `All checks passed.`
- Mueen's `kubectl --context cloudcart-aws get nodes` works from their laptop.
- After `aws-down.ps1` all five lists are empty (screenshot).
- The site itself, in a browser: add an item, open **Cart** and see the checkout form. Over plain `http` this needs the web image from 21 December (`newKey()` in `services/web/src/api.ts`); older images crash with `crypto.randomUUID is not a function`.

### Common errors and fixes

| Error | Fix |
|---|---|
| `MalformedPolicyDocument` on `aws_iam_role.ebs_csi`, then nodes stay `NotReady` and `apply` hangs for about 30 minutes | The principal is misspelt. It must be `pods.eks.amazonaws.com` (with an **s**). The add-ons wait for the role, so the nodes never become ready. Stop with **one** Ctrl+C, fix the file and run `aws-up.ps1` again (the tainted node group is replaced) |
| `kubectl apply` of `gp3.yaml` creates a class with no `type: gp3` | `parameters:` is misspelt (a typo such as `paramerters:` is accepted without an error). Correct it and apply again |
| Cart page crashes with `crypto.randomUUID is not a function` | The site is on plain `http` and not `localhost`. Use a web image built after 21 December, or reach the site through `kubectl port-forward` (`localhost` counts as secure) |
| `kubectl` times out on a k3s context | The laptop is off or on another address. Always pass `--context cloudcart-aws` and do not rely on the default context |
| `init` provider version conflict | Use EKS module 21.x and `init -upgrade` |
| Nodes do not join (`NodeCreationFailure`) | An add-on is missing from the list, or the subnets have no public IPs or internet route |
| PVC `Pending` | `gp3.yaml` was not applied, or the EBS driver has no role: `kubectl --context cloudcart-aws get pods -n kube-system` |
| `Unauthorized` from `kubectl` | Run `aws eks update-kubeconfig` again with the login that created the cluster |
| Spot capacity error | Add a third type, for example `t3.large` |
| `DependencyViolation` when the VPC is destroyed | A load balancer or its security group is left: delete it in the EC2 console |
| `Too many pods` | A `t3.medium` holds 17 pods: use one replica for `web` or `catalog` |

### Cost and clean-up

About $0.17 an hour while it is up: control plane $0.10, nodes about $0.03 to $0.04, load balancer about $0.03, public IPs and disk about $0.01. The first full session (create, test, destroy) cost roughly $0.40. The $5 AWS budget sends its first e-mail at 80%, so expect that e-mail: 6 days of 6 hours are about $6. Run `aws-down.ps1` after every session.

### Pull request checklist

- [ ] `terraform fmt -check` and `validate` pass; lock file committed
- [ ] `kubectl get nodes` and `kubectl get pvc` screenshots; smoke test output
- [ ] Output of `aws-down.ps1` with four empty lists
- [ ] No keys, tfvars or account IDs in the diff
- [ ] How to run and destroy; real cost so far

## 7. Task 4: Route 53 failover (25-26 Dec)

### Goal and why it matters

If AWS fails, the same address must answer from Azure, and if Azure fails too, from Google Cloud. Route 53 checks each cloud every 30 seconds and changes the DNS answer by itself.

**Which path is checked?** `PROJECT_PLAN.md` says `/readyz`, but Traefik sends that path to the website, which always answers 200. Traefik's own `/ping` is not public, and says nothing about the shop. `/api/info` answers 200 even when the database is down. `/api/products/categories` reads the database on every call, so it fails when the catalogue service or Postgres fails. All guides use that one.

### Prerequisites

The domain is bought, and routing is on `main`. For the test: the three clusters are up at the same time.

### Steps

1. Branch and folder:

   ```powershell
   git switch main
   git pull
   git switch -c feat/dns-failover
   New-Item -ItemType Directory -Force infra/live/dns | Out-Null
   ```

2. `infra/live/dns/main.tf`:

   ```hcl
   # DNS failover: app.<domain> answers from AWS, then Azure, then Google Cloud.
   terraform {
     required_version = ">= 1.10"
     backend "s3" {
       key          = "dns/terraform.tfstate"
       region       = "us-east-1"
       use_lockfile = true
       encrypt      = true
     }
     required_providers {
       aws = { source = "hashicorp/aws", version = "~> 6.0" }
     }
   }

   provider "aws" {
     region = "us-east-1"
     default_tags {
       tags = { project = "cloudcart", managed = "terraform" }
     }
   }

   variable "domain" {
     type        = string
     description = "The domain you bought, for example example.com"
   }

   variable "aws_lb_hostname" {
     type        = string
     description = "Last line of aws-up.ps1 (a host name)"
   }

   variable "azure_ip" {
     type        = string
     description = "Last line of azure-up.ps1"
   }

   variable "gcp_ip" {
     type        = string
     description = "Last line of gcp-up.ps1"
   }

   locals {
     health_path = "/api/products/categories" # needs the catalogue service AND the database
     app         = "app.${var.domain}"
     standby     = "standby.${var.domain}"
   }

   resource "aws_route53_zone" "main" {
     name = var.domain
   }

   # ---------- one health check per cloud ----------
   resource "aws_route53_health_check" "aws" {
     fqdn              = var.aws_lb_hostname
     port              = 80
     type              = "HTTP"
     resource_path     = local.health_path
     request_interval  = 30
     failure_threshold = 3 # unhealthy after 3 failures, about 90 seconds
     tags              = { Name = "cloudcart-aws" }
   }

   resource "aws_route53_health_check" "standby" {
     for_each          = { azure = var.azure_ip, gcp = var.gcp_ip }
     ip_address        = each.value
     port              = 80
     type              = "HTTP"
     resource_path     = local.health_path
     request_interval  = 30
     failure_threshold = 3
     tags              = { Name = "cloudcart-${each.key}" }
   }

   # ---------- app.<domain>: AWS first, otherwise the standby name ----------
   data "aws_elb_hosted_zone_id" "main" {} # the zone of AWS's own load balancer names in this region

   resource "aws_route53_record" "app_primary" {
     zone_id         = aws_route53_zone.main.zone_id
     name            = local.app
     type            = "A"
     set_identifier  = "aws"
     health_check_id = aws_route53_health_check.aws.id
     failover_routing_policy {
       type = "PRIMARY"
     }
     alias {
       name                   = var.aws_lb_hostname
       zone_id                = data.aws_elb_hosted_zone_id.main.id
       evaluate_target_health = false # our own health check decides
     }
   }

   resource "aws_route53_record" "app_secondary" {
     zone_id        = aws_route53_zone.main.zone_id
     name           = local.app
     type           = "A"
     set_identifier = "standby"
     failover_routing_policy {
       type = "SECONDARY"
     }
     alias {
       name                   = local.standby
       zone_id                = aws_route53_zone.main.zone_id
       evaluate_target_health = true # follows the health of the two records below
     }
     depends_on = [aws_route53_record.standby]
   }

   # ---------- standby.<domain>: Azure first, otherwise Google Cloud ----------
   resource "aws_route53_record" "standby" {
     for_each = {
       azure = { ip = var.azure_ip, role = "PRIMARY" }
       gcp   = { ip = var.gcp_ip, role = "SECONDARY" }
     }
     zone_id         = aws_route53_zone.main.zone_id
     name            = local.standby
     type            = "A"
     ttl             = 60
     records         = [each.value.ip]
     set_identifier  = each.key
     health_check_id = aws_route53_health_check.standby[each.key].id
     failover_routing_policy {
       type = each.value.role
     }
   }

   output "name_servers" {
     value = aws_route53_zone.main.name_servers
   }
   ```

3. `infra/live/dns/terraform.tfvars` (ignored by Git). Use these placeholder addresses until the clusters are up:

   ```hcl
   domain          = "YOUR_DOMAIN"
   aws_lb_hostname = "placeholder.us-east-1.elb.amazonaws.com"
   azure_ip        = "192.0.2.1"
   gcp_ip          = "192.0.2.2"
   ```

4. **As soon as you have the domain (23-24 Dec)**, create only the zone, and copy the four name servers to your registrar:

   ```powershell
   terraform -chdir=infra/live/dns init "-backend-config=bucket=BUCKET_NAME"
   terraform fmt -recursive infra/live/dns
   terraform -chdir=infra/live/dns validate
   terraform -chdir=infra/live/dns apply "-target=aws_route53_zone.main"
   aws route53 list-hosted-zones-by-name --dns-name YOUR_DOMAIN --max-items 1 --query "HostedZones[0].Id" --output text
   aws route53 get-hosted-zone --id ZONE_ID --query "DelegationSet.NameServers"
   ```

   Then wait until `nslookup -type=NS YOUR_DOMAIN 8.8.8.8` shows them (minutes to a day). Do not delete the zone afterwards: a new zone gets other name servers.

5. When the clusters are up, put the three real addresses in `terraform.tfvars` and apply. **Repeat this after every restart of a cluster**, because its address changes:

   ```powershell
   terraform -chdir=infra/live/dns apply
   nslookup app.YOUR_DOMAIN 8.8.8.8
   ```

6. `scripts/failover-test.ps1`. It stops the catalogue service on AWS and measures how long it takes until another cloud answers:

   ```powershell
   # Measures the DNS failover time. Usage: .\scripts\failover-test.ps1 -Domain example.com
   param(
       [Parameter(Mandatory)][string]$Domain,
       [string]$Context = "cloudcart-aws",
       [int]$TimeoutSeconds = 600
   )
   $ErrorActionPreference = "Stop"
   $url = "http://app.$Domain/api/info"
   [Net.ServicePointManager]::DnsRefreshTimeout = 0   # Windows PowerShell: ask DNS again for every request

   # Which cloud answers now? Clears the DNS cache first, so that we see the real answer.
   function Get-Cloud {
       Clear-DnsClientCache
       try { (Invoke-RestMethod -Uri $url -TimeoutSec 5 -DisableKeepAlive).cloud } catch { "no answer" }
   }

   $before = Get-Cloud
   Write-Output "Before: $before"
   if ($before -ne "aws") { throw "The test must start on AWS. Is AWS up and healthy, and does the DNS point to it?" }

   $timer = [Diagnostics.Stopwatch]::StartNew()
   kubectl --context $Context -n cloudcart scale deploy catalog-service --replicas=0
   if ($LASTEXITCODE -ne 0) { exit 1 }
   $now = $before
   try {
       while ($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
           $now = Get-Cloud
           Write-Output ("{0,4} s  {1}" -f [int]$timer.Elapsed.TotalSeconds, $now)
           if ($now -ne "aws" -and $now -ne "no answer") { break }
           Start-Sleep -Seconds 5
       }
   } finally {
       kubectl --context $Context -n cloudcart scale deploy catalog-service --replicas=2   # always repair AWS
   }
   if ($now -ne "aws" -and $now -ne "no answer") {
       Write-Output "FAILOVER OK: $now answered after $([int]$timer.Elapsed.TotalSeconds) s"
   } else {
       Write-Output "FAILOVER FAILED: still '$now' after $TimeoutSeconds s"
       exit 1
   }
   ```

   Expect 2 to 3 minutes: about 90 seconds for the health check and up to 60 for DNS. A few minutes after the repair, the address goes back to AWS.

7. **Test the whole chain.** **To verify**: AWS documents alias records that point to other records of the same zone, but not this exact chain of two failover levels, so prove it. Run the script (AWS to Azure). Then stop the catalogue on AWS **and** Azure by hand, wait 3 minutes, and check that `app.YOUR_DOMAIN/api/info` answers `gcp`. Scale both back (`--replicas=2` on AWS, `--replicas=1` on Azure). If Google Cloud never answers, submit with two clouds and write that down.

8. Write `docs/runbooks/failover.md`: how the chain works, the measured times, the test commands, and what a person must still do at a real takeover (switch `orders.readOnly` off on the standby; restore first if its data is old). State the limits honestly: DNS is a single provider, there is no HTTPS yet, and some resolvers keep an old answer longer than 60 seconds.

### Check that it is done

- `failover-test.ps1` prints `FAILOVER OK` with a time; the third cloud was tested once by hand.
- Route 53, Health checks: three checks, `Healthy` (screenshot).
- The standby answers read-only: the site works, orders are blocked until the takeover. That is by design.

### Common errors and fixes

| Error | Fix |
|---|---|
| `nslookup` does not find the domain | Name servers at the registrar are not updated: copy all four and wait |
| Health check `Unhealthy` while the site works | Open `http://ADDRESS/api/products/categories` in the browser: it must show a list. If the address is old, repeat step 5 |
| Alias target not allowed | The host name must be the AWS load balancer of us-east-1, without `http://` |
| Failover takes much longer | Your resolver caches: check with `nslookup app.YOUR_DOMAIN 8.8.8.8` |
| The test says it does not start on AWS | The AWS health check has not recovered from the last test. Wait 3 minutes |

### Cost and clean-up

Zone $0.50 a month (free if deleted within 12 hours), three health checks about $0.50 to $0.75 each a month, domain $2 to $12 a year. At the end: `terraform -chdir=infra/live/dns destroy`. Switch off auto-renew at the registrar if you do not want to keep the domain.

### Pull request checklist

- [ ] `terraform fmt -check` and `validate` pass; no `terraform.tfvars` in the diff
- [ ] Output of `failover-test.ps1`, screenshot of the health checks
- [ ] `docs/runbooks/failover.md` with the measured time
- [ ] How to run and destroy; real cost so far

## 8. Reviews and the daily routine

Review in this order to unblock people: the budgets of Sachin and Mahi (task A), then their clusters, then Mueen's work (buckets, CronJob).

Review checklist you can paste into comments:

- [ ] No key, token, SAS (`sig=`), webhook (`hooks.slack.com`), password, subscription, account or project ID, or state bucket name in the diff or the screenshots
- [ ] CI is green; `.terraform.lock.hcl` is committed
- [ ] Every resource has tags or labels `project` and `managed`
- [ ] No NAT gateway, application gateway or other fixed-cost extra
- [ ] Budget alert exists in code (Azure and GCP)
- [ ] CronJob only on AWS; `orders.readOnly: true` on the standbys
- [ ] Destroy path documented and tested (Kubernetes things first)
- [ ] Real cost so far is written down

Every evening: ask each teammate "is your cluster destroyed?" and note the real cost.

**Cost report.** Create `docs/cost.md` on 27 Dec and fill it on 29 Dec. Cost pages are 24 to 48 hours late, so read them again after the last session. Where to look: AWS Cost Explorer (group by service), Azure Cost Management (cost analysis), Google Cloud Billing (reports).

```markdown
# Cost report

| Cloud | Budget (USD) | Hours the cluster ran | Estimate per hour | Estimated total | Real total | Paid by credit |
|---|---|---|---|---|---|---|
| AWS | 5 | | 0.17 | | | |
| Azure | 30 | | 0.16 | | | |
| Google Cloud | 30 | | 0.06 | | | |
| Domain | - | - | - | | | no |

What kept the cost low: no NAT gateway, Spot nodes on AWS and Google, one zonal GKE cluster, small standbys, clusters destroyed after every session, dumps deleted after 7 days.

Proof: a screenshot of each cost page (account IDs hidden), and of each console after the final destroy.
```

## 9. Timeline (yours)

| Date | You do |
|---|---|
| 21 Dec | Section 1. Finish the chart: container name, routing |
| 22 Dec | Chart merged; CI workflows. Review the budget pull requests of Sachin and Mahi |
| 23 Dec | Buy the domain, create the zone; EKS code |
| 24 Dec | EKS and deploy; access for Mueen (6a) |
| 25 Dec | Public URL on AWS; scrape annotations; Route 53 records |
| 25-26 Dec | Postgres StatefulSet; failover test |
| 27 Dec | Reviews; restore tests with Mueen, Sachin and Mahi; start `docs/cost.md` |
| 28 Dec | Game day with everyone (operations.md, task 4, step 5) and failover test; record RTO and RPO |
| 29 Dec | README, ADRs, runbooks, cost report, demo video |
| 30 Dec | Submit, then the final day below |

### Final day (30 December)

Follow the shared order in [README.md](README.md), "Final day". Your steps:

1. Submit, and save all evidence.
2. `terraform -chdir=infra/live/dns destroy`, then `.\scripts\aws-down.ps1`.
3. **Wait for Mueen's message** that the buckets are destroyed, then remove their access (6a, step 5) and destroy the rest of the AWS folder: `terraform -chdir=infra/live/aws destroy`. It removes the VPC and the storage driver's role.
4. Wait until Sachin, Mahi and Mueen have finished their last `terraform destroy`. Then delete their state keys and `team.tf` as in [state-access.md](../state-access.md), "Lost keys and clean-up".
5. Look at all three consoles together (screenshots), and again two days later at the cost pages.
6. The state bucket and the budget of `infra/live/bootstrap` cost almost nothing: leave them until the project has been graded. When you delete them, do it last. The bucket has versioning, so S3 deletes it only after you empty it in the console (**Empty** also removes the old versions).

## 10. After submission (not part of the 30 December deadline)

- **Active-passive replication.** Proposed method: CloudNativePG; the primary on EKS archives to S3; replica clusters on AKS and GKE read from there. A replica is read-only, promotion is manual, and the CronJob's `PGHOST` changes to the new read-write Service. **To verify** then, in the CloudNativePG documentation: replica clusters from an object store.
- **Active-active.** Dropped first.
- **DR strategy script** `scripts/dr.ps1 -Strategy backup|passive`: calls the `*-up.ps1` scripts and `dr-restore.ps1`. Every `*-up.ps1` prints the public address as its last line and exits with 0 on success.

## 11. Where the guides differ from the older documents

| Document says | The guides do | Why |
|---|---|---|
| `PROJECT_PLAN.md`: AKS on `B2s` nodes, one of them Spot | 2 regular `Standard_D2as_v5` | AKS does not support B-series for system nodes, and Spot does not support B-series |
| `PROJECT_PLAN.md`: health check on `/readyz` | `/api/products/categories` | From outside, `/readyz` reaches the website, not a service |
| `PROJECT_PLAN.md`: Gateway API routes | Traefik with its rules in a ConfigMap (`traefik.yaml` in the chart) | The same rules as `local/traefik.yml`, and nothing extra to install in the cluster |
| `PROJECT_PLAN.md` section 5: a `backup-storage` module in each cloud | One folder `infra/live/ops/` with the three buckets | Your decision: Mueen owns the buckets |
| `PROJECT_PLAN.md`: one `up.ps1` for all | One script per cloud with the same interface | You, Sachin and Mahi each run your own; `up.ps1` can call them later |
| `PROJECT_PLAN.md`: tags `owner`, `env`, `managed-by` | `project` and `managed` | As in `infra/live/aws` |

## 12. Still marked "to verify" in the guides

Everything else was checked in official documentation, or by running the tools locally. These need a real account:

| What | Where | How to check |
|---|---|---|
| The failover chain with two levels | section 7, step 7 | Stop AWS and Azure; Google Cloud must answer |
| The alert query models | operations.md, task 6, step 5 | After the apply no rule shows `Error` in Grafana |
| Free synthetic-monitoring runs a month | operations.md, task 5 | The Usage page of the Grafana stack |
| CloudNativePG replica clusters | section 10 | After the submission |
