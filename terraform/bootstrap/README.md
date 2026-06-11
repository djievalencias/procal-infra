# bootstrap/

The chicken-and-egg solver. Every other Terraform config in this repo uses an
S3 backend (`backend "s3"` with `use_lockfile = true`), but that bucket must
exist *before* Terraform can initialize against it.

This config has **no backend block** — it uses **local state** — and creates
exactly one thing: the state bucket `procal-tfstate-<account-id>`, with:

- versioning **on** (state history / recovery),
- SSE (`aws:kms`) at rest,
- public access fully **blocked**,
- a **TLS-only** bucket policy (denies any non-HTTPS request).

State locking is **S3-native** (`use_lockfile = true`, Terraform >= 1.10) — there
is deliberately **no DynamoDB lock table**.

## Run once, by hand

```sh
cd terraform/bootstrap
terraform init      # local backend
terraform apply     # creates procal-tfstate-<acct>
terraform output state_bucket
```

Run by a human/bootstrap identity (admin), **not** a Bitbucket OIDC role — the
OIDC provider and CI roles don't exist yet (they are created later in `shared/`).

After this, point every `backend.tf` at the bucket name printed by
`terraform output state_bucket`, then `terraform init` the rest of the estate.
