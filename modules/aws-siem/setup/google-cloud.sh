#!/usr/bin/env bash
# Google's side of the SIEM's connection: lets the collector's AWS role, and
# nothing else, act as one service account. No key is made. Jumpstart's app
# gives the command.
#
# Run in Google Cloud Shell (shell.cloud.google.com), signed in as a super
# admin of your Google domain. It only creates what's missing, so it's safe to
# run again. It prints what's left: domain-wide delegation, which Google only
# offers in the Admin console, and the command for AWS CloudShell.
#
#   bash google-cloud.sh --account <log account> --region <region> --admin <admin email> [--project <project id>]
set -euo pipefail

die() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
account="" region="" admin="" project="${GOOGLE_CLOUD_PROJECT:-}"
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value."
  case "$1" in
    --account) account="$2" ;;
    --region) region="$2" ;;
    --admin) admin="$2" ;;
    --project) project="$2" ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift 2
done
[[ "$account" =~ ^[0-9]{12}$ ]] && [ -n "$region" ] && [ -n "$admin" ] || die "--account, --region and --admin are needed. Copy the command from Jumpstart's app."
if [ -z "$project" ]; then
  echo "Your projects:" >&2
  gcloud projects list --format='value(projectId)' >&2
  die "Run this again with --project and the one Jumpstart set up for Terraform."
fi

role="aws-security-siem-collect-role" pool="jumpstart-siem" provider="aws-log-account"
sa_name="jumpstart-siem" sa="jumpstart-siem@${project}.iam.gserviceaccount.com"
number=$(gcloud projects describe "$project" --format='value(projectNumber)')

say "APIs in $project"
gcloud services enable --project="$project" admin.googleapis.com iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com

say "Service account $sa"
if ! gcloud iam service-accounts describe "$sa" --project="$project" > /dev/null 2>&1; then
  gcloud iam service-accounts create "$sa_name" --project="$project" --display-name="Jumpstart SIEM, reads audit logs"
  # Google can take a few seconds to know a new account everywhere.
  for _ in 1 2 3 4 5 6; do gcloud iam service-accounts describe "$sa" --project="$project" > /dev/null 2>&1 && break; sleep 5; done
fi

say "Trust for $role in AWS account $account"
if ! gcloud iam workload-identity-pools describe "$pool" --location=global --project="$project" > /dev/null 2>&1; then
  gcloud iam workload-identity-pools create "$pool" --location=global --project="$project" --display-name="Jumpstart SIEM"
fi
condition="assertion.arn.startsWith('arn:aws:sts::${account}:assumed-role/${role}/')"
if ! gcloud iam workload-identity-pools providers describe "$provider" --workload-identity-pool="$pool" --location=global --project="$project" > /dev/null 2>&1; then
  gcloud iam workload-identity-pools providers create-aws "$provider" \
    --workload-identity-pool="$pool" --location=global --project="$project" --account-id="$account" \
    --attribute-mapping="google.subject=assertion.arn,attribute.aws_role=assertion.arn.extract('assumed-role/{role_name}/')" \
    --attribute-condition="$condition"
fi
# Token Creator: the collector signs its own delegation request as the service account.
gcloud iam service-accounts add-iam-policy-binding "$sa" --project="$project" \
  --member="principalSet://iam.googleapis.com/projects/$number/locations/global/workloadIdentityPools/$pool/attribute.aws_role/$role" \
  --role=roles/iam.serviceAccountTokenCreator --condition=None > /dev/null

client_id=$(gcloud iam service-accounts describe "$sa" --project="$project" --format='value(oauth2ClientId)')
say "Done. Two things left:"
cat <<END

1. Open https://admin.google.com/ac/owl/domainwidedelegation
   click Add new, and paste

     Client ID:     $client_id
     OAuth scopes:  https://www.googleapis.com/auth/admin.reports.audit.readonly

2. In AWS CloudShell, in account $account, run

bash <(curl -fsSL https://raw.githubusercontent.com/jumpstartsf/modules/v1/modules/aws-siem/setup/connect.sh) google --account $account --region $region --audience //iam.googleapis.com/projects/$number/locations/global/workloadIdentityPools/$pool/providers/$provider --service-account $sa --admin $admin
END
