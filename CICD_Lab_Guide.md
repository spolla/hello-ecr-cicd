# Hello-ECR CI/CD Lab — End to End

**Git → Jenkins → ECR → EKS, with infrastructure by Terraform.**
A single change to `index.html` flows automatically to a live app on Kubernetes.
Account `623577190665` · Region `us-west-2` · Project folder `~/Desktop/hello-ecr-cicd`

---

## 0. The big picture

Two pipelines run at **different speeds**. Keeping them separate is the whole game.

| | Infra pipeline | App pipeline |
|---|---|---|
| Tool | **Terraform** | **Jenkins → ECR → EKS** |
| Builds | ECR repo, VPC, EKS cluster + nodes | your image, then deploys it |
| Runs | **once** (then only on infra changes) | **every git push** |

```
   ONE-TIME (Terraform):  terraform apply -> ECR + VPC + EKS + nodes

   YOU edit index.html -> git push
        |  (webhook POST to /github-webhook/)
        v
   Git repo ---> JENKINS: 1 checkout  2 build (tag=git SHA)  3 push -> ECR
                          4 kubectl apply -> EKS
                                   |
                                   v  rolling update
                          EKS: new pods up -> old drain -> Service(ELB) -> users
```

![CI/CD flow](/Users/surendrapolla/Desktop/hello-ecr-cicd/diagrams/cicd_flow.png){width=100%}

The key trick: the image is tagged with the **git commit SHA** (immutable), not `latest`.
That one tag ties *this code* to *this image* to *this deployment* — and makes rollback trivial.

---

## 1. Prerequisites

Install these once (macOS with Homebrew):

```
brew install git awscli kubectl terraform eksctl ngrok
# Docker Desktop: install from https://www.docker.com/products/docker-desktop
```

Verify everything, and confirm AWS is configured:

```
git --version && docker --version && aws --version && kubectl version --client
terraform version && eksctl version
aws sts get-caller-identity      # must print your account 623577190665
```

If the identity line fails, run `aws configure` and enter your access key, secret, and `us-west-2`.

You also need a **GitHub account** and (optional but easier) the GitHub CLI:

```
brew install gh && gh auth login
```

---

## 2. The project files

They already exist in `~/Desktop/hello-ecr-cicd`:

```
hello-ecr-cicd/
├── index.html            # the web app
├── Dockerfile            # packages app on nginx:alpine
├── Jenkinsfile           # the pipeline (checkout -> build -> push -> deploy)
├── .gitignore
├── jenkins/
│   └── Dockerfile        # custom Jenkins image (docker + aws + kubectl)
├── k8s/
│   ├── deployment.yaml   # 2 replicas, rolling update, reads ConfigMap+Secret
│   ├── service.yaml      # LoadBalancer -> public AWS ELB
│   ├── configmap.yaml    # non-sensitive settings
│   └── secret.yaml       # sensitive values (demo)
└── infra/
    └── main.tf           # Terraform: ECR + VPC + EKS
```

---

## 3. Create the Git repo and push to GitHub

```
cd ~/Desktop/hello-ecr-cicd
git init
git add .
git commit -m "Initial commit: hello-ecr CI/CD lab"
git branch -M main
```

**Create the GitHub repo and push.** Easiest with the GitHub CLI:

```
gh repo create hello-ecr-cicd --public --source=. --remote=origin --push
```

**Or manually:** create an empty repo named `hello-ecr-cicd` at github.com/new (no README),
then:

```
git remote add origin https://github.com/<YOUR_USERNAME>/hello-ecr-cicd.git
git push -u origin main
```

Confirm the files show up on GitHub. This repo URL is what Jenkins will watch.

---

## 4. Provision infrastructure with Terraform (run once)

This builds the ECR repo, a VPC, and the EKS cluster with 2 worker nodes — the architecture below:

![EKS architecture](/Users/surendrapolla/Desktop/hello-ecr-cicd/diagrams/eks_arch.png){width=54%}

```
cd ~/Desktop/hello-ecr-cicd/infra
terraform init
terraform plan          # review what will be created
terraform apply         # type 'yes'  (~15-20 minutes)
```

When it finishes it prints outputs (`ecr_url`, `cluster_name`). Point `kubectl` at the cluster:

```
aws eks update-kubeconfig --name demo-eks --region us-west-2
kubectl get nodes        # should list 2 Ready nodes
```

> **Cost starts now.** EKS control plane + 2× t3.medium + NAT gateway + (later) ELB is
> roughly **$5–8/day**. Do Section 13 (teardown) when you are done for the day.

---

## 5. Manual dry run — prove it works before automating

Always confirm the build/push/deploy works by hand first; then Jenkins just automates it.

```
cd ~/Desktop/hello-ecr-cicd
export AWS_REGION=us-west-2
export ACCOUNT_ID=623577190665
export REPO=hello-ecr
export REGISTRY=$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com

docker build --platform linux/amd64 -t $REGISTRY/${REPO}:manual .
aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $REGISTRY
docker push $REGISTRY/${REPO}:manual
```

> **zsh users:** always brace the variable — `${REPO}:manual`, not `$REPO:manual`.
> In zsh `:m...` / `:l...` are treated as modifiers and silently mangle the tag.

Deploy it by hand:

```
sed "s|IMAGE_PLACEHOLDER|$REGISTRY/${REPO}:manual|g" k8s/deployment.yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml
kubectl rollout status deployment/hello-ecr
kubectl get svc hello-ecr        # copy the EXTERNAL-IP (an ELB hostname)
```

Open the `EXTERNAL-IP` in a browser (give the ELB 2–3 min to go live). You should see **v1**.
Now automate all of that with Jenkins.

---

## 6. Stand up Jenkins (custom image with the tools baked in)

The stock Jenkins image has **no** docker/aws/kubectl — the pipeline would fail. Build ours:

```
cd ~/Desktop/hello-ecr-cicd/jenkins
docker build -t jenkins-cicd:lts .
```

Run it, mounting the host Docker socket so Jenkins can build images:

```
docker run -d --name jenkins -p 8080:8080 -p 50000:50000 \
  -v jenkins_home:/var/jenkins_home \
  -v /var/run/docker.sock:/var/run/docker.sock \
  jenkins-cicd:lts
```

Get the first-run admin password and open the UI:

```
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

Go to `http://localhost:8080` → paste password → **Install suggested plugins** → create your admin user.

> **Docker socket permission denied?** On Docker Desktop for Mac the mounted socket is
> usually usable. If a build says `permission denied .../docker.sock`, restart the
> container adding `-u root` (lab-only shortcut), or match the socket's group GID.

---

## 7. Configure Jenkins: plugins, AWS credentials, EKS access

> **First — how to read the placeholders.** Anything in `<angle brackets>` means *"replace this
> with your own value."* Here is every placeholder in this lab and how to get its real value:
>
> | Placeholder | What it is | Get the real value with |
> |---|---|---|
> | `<YOUR_USERNAME>` | your GitHub username | your GitHub profile URL |
> | `<jenkins-user>` | the **IAM user** Jenkins signs in as | `aws iam get-user --query User.UserName --output text` |
> | `$JENKINS_ARN` | that IAM user's full **ARN** | `aws sts get-caller-identity --query Arn --output text` |
>
> **The simple path (do this):** let Jenkins use the **same IAM user you already run `aws` and
> Terraform with**. Because that user *created* the cluster, it is **already a cluster admin** —
> so you can **skip 7c entirely**. You only need 7c if Jenkins uses a *different* IAM user.

**7a. Install extra plugins.** *Manage Jenkins → Plugins → Available* — install, then restart:

- **Docker Pipeline**
- **Pipeline: AWS Steps** + **CloudBees AWS Credentials** (this adds the "AWS Credentials" type)
- **GitHub** (usually already there from the suggested set)

**7b. Give Jenkins an AWS identity.** Jenkins needs AWS keys to push to ECR and deploy to EKS.
Reuse the IAM user already configured on your Mac — first confirm who that is, then make a key
for it:

```
aws sts get-caller-identity      # shows the Account and the IAM user ARN you are using now
aws iam create-access-key        # creates a key for THAT user -> copy AccessKeyId + SecretAccessKey
```

*(No `--user-name` needed — `create-access-key` defaults to you. If you still have the keys from
`aws configure`, just reuse those. IAM allows max 2 keys per user.)*

Now add them in Jenkins → *Manage Jenkins → Credentials → System → Global credentials → Add
Credentials*:

- **Kind:** AWS Credentials
- **ID:** `aws-creds`   ← must **exactly** match `credentialsId` in the `Jenkinsfile`
- **Access Key ID / Secret Access Key:** paste the two values from above

> Production alternative: run Jenkins on EC2/EKS with an **IAM role** — no static keys at all.

**7c. (Skip this if you used your own admin user in 7b.)** Only needed when Jenkins signs in as a
*different* IAM user. AWS keys alone are not enough — Kubernetes keeps its **own** permission
list, so the user must also be **mapped into the cluster**, or `kubectl` fails with
`You must be logged in to the server (Forbidden)`. Map it:

```
# Grab the ARN of the user Jenkins uses (run while configured as that user):
JENKINS_ARN=$(aws sts get-caller-identity --query Arn --output text)
echo $JENKINS_ARN          # sanity-check it looks like arn:aws:iam::623577190665:user/...

aws eks create-access-entry --cluster-name demo-eks --region us-west-2 --principal-arn $JENKINS_ARN
aws eks associate-access-policy --cluster-name demo-eks --region us-west-2 \
  --principal-arn $JENKINS_ARN --access-scope type=cluster \
  --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy
```

> **The two-grants mental model:** AWS keys (7b) let Jenkins call the **AWS API** — e.g. push to
> ECR. The **access entry** (7c) adds that same IAM user to **Kubernetes' own** access list so
> `kubectl` works. Different systems, two separate grants.

### 7d. Add two cluster users — one read-only, one cluster-admin

EKS maps an IAM identity to Kubernetes permissions with an **access entry**. We'll add two,
using **two different tools** so you see both:

- `eks-viewer` → read-only, via the **`aws` CLI** + AWS-managed `AmazonEKSViewPolicy`
- `eks-admin`  → cluster-admin, via **`eksctl`** mapped to the built-in `system:masters` group

**Read-only user (aws CLI):**

```
aws iam create-user --user-name eks-viewer
VIEWER_ARN=$(aws iam get-user --user-name eks-viewer --query User.Arn --output text)

aws eks create-access-entry --cluster-name demo-eks --region us-west-2 --principal-arn $VIEWER_ARN
aws eks associate-access-policy --cluster-name demo-eks --region us-west-2 \
  --principal-arn $VIEWER_ARN --access-scope type=cluster \
  --policy-arn arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy
```

**Cluster-admin user (eksctl):**

```
aws iam create-user --user-name eks-admin
ADMIN_ARN=$(aws iam get-user --user-name eks-admin --query User.Arn --output text)

eksctl create accessentry \
  --cluster demo-eks --region us-west-2 \
  --principal-arn $ADMIN_ARN \
  --kubernetes-groups system:masters \
  --kubernetes-username eks-admin
```

`system:masters` is Kubernetes' built-in super-user group, so this makes `eks-admin` a full
cluster admin. Confirm both entries exist:

```
eksctl get accessentry --cluster demo-eks --region us-west-2
```

**Let each user connect and feel the difference.** They need an access key and permission to
*find* the cluster (so `update-kubeconfig` works):

```
for U in eks-viewer eks-admin; do
  aws iam put-user-policy --user-name $U --policy-name eks-describe \
    --policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["eks:DescribeCluster","eks:ListClusters"],"Resource":"*"}]}'
  aws iam create-access-key --user-name $U      # save the AccessKeyId + SecretAccessKey
done
```

Configure a profile with the **viewer** keys and test:

```
aws configure --profile eks-viewer            # paste viewer keys, region us-west-2
aws eks update-kubeconfig --name demo-eks --region us-west-2 --profile eks-viewer --alias viewer
kubectl config use-context viewer
kubectl get pods                               #  allowed (read)
kubectl delete deployment hello-ecr            #  DENIED: forbidden (read-only)
```

Do the same with the **admin** keys (`--profile eks-admin`, `--alias admin`) — both commands
succeed. Switch back to your own context afterwards:

```
kubectl config get-contexts                    # list all; find your original one
kubectl config use-context <your-cluster-context>
```

> The **access entry** decides what a user can do *inside* Kubernetes; the tiny
> `eks:DescribeCluster` IAM policy only lets the AWS CLI fetch cluster info to build kubeconfig.

---

## 8. Create the pipeline job

In Jenkins: **New Item** → name `hello-ecr-cicd` → **Pipeline** → OK. In the config:

- **Pipeline → Definition:** *Pipeline script from SCM*
- **SCM:** Git → Repository URL `https://github.com/<YOUR_USERNAME>/hello-ecr-cicd.git`
- **Branch:** `*/main`
- **Script Path:** `Jenkinsfile`
- Save.

Click **Build Now** once to confirm the whole chain works manually. Watch the stages
Checkout → Build → Push → Deploy go green. This proves everything *except* the auto-trigger.

---

## 9. Wire the webhook — the auto-trigger (ngrok + GitHub)

A webhook is **two halves**: the job must listen, and GitHub must know where to knock.

**9a. Job listens.** Our `Jenkinsfile` already has `triggers { githubPush() }`. (In the job UI
this corresponds to *"GitHub hook trigger for GITScm polling"*.)

**9b. Expose local Jenkins to the internet.** GitHub cannot reach `localhost`, so tunnel it:

```
ngrok config add-authtoken <your-ngrok-token>   # from ngrok.com dashboard (free)
ngrok http 8080
```

ngrok prints a public URL like `https://ab12cd34.ngrok-free.app`. Keep this terminal open.

**9c. Add the webhook in GitHub.** Repo → **Settings → Webhooks → Add webhook**:

- **Payload URL:** `https://ab12cd34.ngrok-free.app/github-webhook/`  (note the trailing slash)
- **Content type:** `application/json`
- **Which events:** *Just the push event*
- Add webhook. GitHub sends a test ping — it should show a green check.

> No public URL / don't want ngrok? Use polling instead: in the `Jenkinsfile` comment
> `githubPush()` and uncomment `pollSCM('H/2 * * * *')`, then push. Jenkins checks every ~2 min.

---

## 10. The moment of truth — change code, watch it flow

**Step 1 — edit `index.html`**, change the headline:

```
<h1>Version 2 — shipped automatically by my pipeline</h1>
```

**Step 2 — commit and push:**

```
cd ~/Desktop/hello-ecr-cicd
git commit -am "headline v2"
git push
```

**Step 3 — watch it happen automatically:**

- GitHub POSTs to your ngrok URL → the Jenkins job starts on its own (no Build Now).
- In Jenkins, open the running build → **Console Output**. You'll see the git SHA become the
  image tag, the `docker push`, and the `kubectl apply`.
- In a terminal, watch the rolling update — new pods start, old ones drain, zero downtime:

```
kubectl get pods -w
```

**Step 4 — see the result.** Refresh the ELB URL (`kubectl get svc hello-ecr`) → you now see
**Version 2**. New images also appear under **ECR → hello-ecr** in the console, one tag per commit.

That is the full loop: *code change → build → registry → cluster → live*, hands-off.

---

## 11. ConfigMap + Secret (simple)

Apps shouldn't hardcode settings. Kubernetes gives you two objects for this:

- **ConfigMap** — non-sensitive settings, plain text.
- **Secret** — sensitive values (base64-encoded; use `stringData` to type them in plainly).

Two tiny files are already in `k8s/`:

```
# k8s/configmap.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: hello-config
data:
  APP_ENV: "production"
  APP_GREETING: "Hello from a ConfigMap"
```

```
# k8s/secret.yaml
apiVersion: v1
kind: Secret
metadata:
  name: hello-secret
type: Opaque
stringData:
  APP_API_KEY: "s3cr3t-demo-key"
```

The Deployment already pulls both in as environment variables (marked `optional`, so the pod
starts even before these exist):

```
          envFrom:
            - configMapRef:
                name: hello-config
                optional: true
            - secretRef:
                name: hello-secret
                optional: true
```

Apply them, then roll the pods so they pick up the values:

```
kubectl apply -f k8s/configmap.yaml
kubectl apply -f k8s/secret.yaml
kubectl rollout restart deployment/hello-ecr
kubectl rollout status  deployment/hello-ecr
```

See the injected values inside a running pod:

```
kubectl exec deploy/hello-ecr -- env | grep APP_
# APP_ENV=production
# APP_GREETING=Hello from a ConfigMap
# APP_API_KEY=s3cr3t-demo-key
```

> **base64 is not encryption.** A Secret is only base64-encoded at rest unless you enable KMS
> envelope encryption. For real secrets use AWS Secrets Manager or Sealed Secrets — but this is
> the simple mental model.

---

## 12. Rollback (the payoff of SHA tags)

Because every deploy is an immutable image, undo is one command — no rebuild:

```
kubectl rollout undo deployment/hello-ecr
kubectl rollout history deployment/hello-ecr    # see the revisions
```

---

## 13. Teardown — stop the cost

Do this when finished. **Delete the Service first** so the ELB is removed before the VPC
(an orphaned ELB blocks `terraform destroy`).

```
kubectl delete -f ~/Desktop/hello-ecr-cicd/k8s/service.yaml
cd ~/Desktop/hello-ecr-cicd/infra
terraform destroy        # type 'yes'

docker stop jenkins && docker rm jenkins      # stop Jenkins
```

The two IAM users are outside Terraform — remove them too:

```
for U in eks-viewer eks-admin; do
  aws iam delete-user-policy --user-name $U --policy-name eks-describe 2>/dev/null
  for K in $(aws iam list-access-keys --user-name $U --query 'AccessKeyMetadata[].AccessKeyId' --output text); do
    aws iam delete-access-key --user-name $U --access-key-id $K
  done
  aws iam delete-user --user-name $U
done
```

Verify in the console that the EKS cluster, NAT gateway, and load balancer are gone.

---

## 14. Troubleshooting

| Symptom | Cause & fix |
|---|---|
| `repository 'hello-ecratest' does not exist` | zsh ate `:latest` as a modifier. Use `${REPO}:latest`. |
| `exec format error` when pod runs | Image built for arm64 on your Mac. Rebuild with `--platform linux/amd64`. |
| Jenkins build: `docker: not found` | Using stock Jenkins image. Use the custom `jenkins/Dockerfile`. |
| `permission denied /var/run/docker.sock` | Socket group mismatch. Restart Jenkins with `-u root` (lab) or fix GID. |
| `kubectl ... error: You must be logged in (Forbidden)` | IAM identity not mapped in EKS. Add an access entry (7c/7d). |
| `eksctl create accessentry` says already exists | Entry is there — check `eksctl get accessentry --cluster demo-eks`. |
| Webhook does nothing on push | ngrok URL wrong/expired, missing trailing `/github-webhook/`, or job trigger not set. Check GitHub → Webhooks → Recent Deliveries. |
| Service `EXTERNAL-IP` stuck `<pending>` | ELB still provisioning (wait 2–3 min) or subnets missing the `kubernetes.io/role/elb` tag. |
| `terraform destroy` hangs on VPC | Orphaned ELB. Delete the k8s Service first, then destroy. |

---

## 15. Interview talking points

- **Two cadences:** Terraform manages slow-changing infrastructure; Jenkins manages
  fast-changing application deploys. Never mix them.
- **Immutable artifacts:** tag images by git SHA, not `latest`. The exact bytes built once are
  promoted across environments; rollback = redeploy a previous tag.
- **Two layers of access:** an EKS **access entry** (IAM → cluster) plus Kubernetes **RBAC**
  (groups/policies like `AmazonEKSViewPolicy` or `system:masters`) decide who can do what.
- **Pipeline-as-code vs platform setup:** the `Jenkinsfile` is versioned in the repo; the
  Jenkins controller, credentials, EKS access mapping, and webhook are one-time platform setup.
- **The webhook is two halves:** a listener in the job (`githubPush`) + a webhook in GitHub
  pointing at Jenkins. Neither alone triggers a build.
- **Config vs secrets:** ConfigMaps for settings, Secrets for sensitive data — and base64 is
  encoding, not encryption (use KMS / Secrets Manager for real secrets).
- **Zero-downtime:** `RollingUpdate` with `maxUnavailable: 0` plus a readiness probe means
  traffic only shifts to new pods once they answer.
