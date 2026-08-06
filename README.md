# hello-ecr-cicd

End-to-end CI/CD lab: **Git → Jenkins → ECR → EKS**, with infra by **Terraform**.
A one-line change to `index.html` flows automatically to a live app on EKS.

## Files
| Path | Purpose |
|------|---------|
| `index.html`          | the demo web app |
| `Dockerfile`          | packages the app on `nginx:alpine` |
| `k8s/deployment.yaml` | how it runs on EKS (2 replicas, rolling update, reads config+secret) |
| `k8s/service.yaml`    | exposes it via an AWS load balancer |
| `k8s/configmap.yaml`  | non-sensitive settings injected as env vars |
| `k8s/secret.yaml`     | sensitive values injected as env vars (demo) |
| `Jenkinsfile`         | the pipeline: checkout → build → push → deploy |
| `jenkins/Dockerfile`  | custom Jenkins image with docker + aws + kubectl |
| `infra/main.tf`       | Terraform: ECR + VPC + EKS (run once) |

## Full walkthrough
See **CICD_Lab_Guide.pdf** for the complete, nothing-skipped steps: git repo creation,
Terraform, Jenkins, webhook via ngrok, two cluster users (read-only via `aws` CLI +
cluster-admin via `eksctl`), ConfigMap/Secret, deploy, rollback, teardown.

## Cost warning
A real EKS cluster + NAT + ELB runs ~$5–8/day. **Always** run the teardown
(Section 13 of the guide) when finished.
