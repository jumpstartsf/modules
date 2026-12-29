#!/usr/bin/env bash
# Lets the SIEM read your Google sign-in and admin logs, with no key to store.
# Jumpstart's app gives you the command.
#
# Run it in Google Cloud Shell (shell.cloud.google.com), signed in as a super
# admin of your Google domain. It only creates what's missing, so it's safe to
# run again. It ends by printing the two steps left: domain-wide delegation in
# the Admin console, and a command for AWS CloudShell.
#
#   bash google-cloud.sh --account <log account> --region <region> --admin <admin email> [--project <project id>]
#                        [--ref <commit> --sha256 <connect.sh's checksum>]
set -euo pipefail

die() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
account="" region="" admin="" project="${GOOGLE_CLOUD_PROJECT:-}" ref="" sha=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value."
  case "$1" in
    --account) account="$2" ;;
    --region) region="$2" ;;
    --admin) admin="$2" ;;
    --project) project="$2" ;;
    --ref) ref="$2" ;;
    --sha256) sha="$2" ;;
    *) die "Unknown argument: $1" ;;
  esac
  shift 2
done
[[ "$account" =~ ^[0-9]{12}$ ]] && [ -n "$region" ] && [ -n "$admin" ] || die "--account, --region and --admin are needed. Copy the command from Jumpstart's app."
# The commit and checksum of connect.sh, which the last step runs in AWS. Jumpstart's app fills them in.
if [ -n "$ref$sha" ]; then
  [[ "$ref" =~ ^[0-9a-f]{40}$ && "$sha" =~ ^[0-9a-f]{64}$ ]] || die "--ref and --sha256 go together. Copy the command from Jumpstart's app."
fi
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
  # A new account can take a few seconds to appear.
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
# Lets the collector sign in as this service account.
gcloud iam service-accounts add-iam-policy-binding "$sa" --project="$project" \
  --member="principalSet://iam.googleapis.com/projects/$number/locations/global/workloadIdentityPools/$pool/attribute.aws_role/$role" \
  --role=roles/iam.serviceAccountTokenCreator --condition=None > /dev/null

client_id=$(gcloud iam service-accounts describe "$sa" --project="$project" --format='value(oauth2ClientId)')
download="curl -fsSLo connect.sh https://raw.githubusercontent.com/jumpstartsf/modules/${ref:-v1}/modules/aws-siem/setup/connect.sh"
# A file that isn't the one this was written with is deleted, so it can't be run.
[ -z "$sha" ] || download="$download && echo \"$sha  connect.sh\" | sha256sum -c || rm -f connect.sh"
say "Done. Two things left:"
cat <<END

1. Open https://admin.google.com/ac/owl/domainwidedelegation
   click Add new, and paste

     Client ID:     $client_id
     OAuth scopes:  https://www.googleapis.com/auth/admin.reports.audit.readonly

2. In AWS CloudShell, in account $account, download connect.sh

$download

   then run it

bash connect.sh google --account $account --region $region --audience //iam.googleapis.com/projects/$number/locations/global/workloadIdentityPools/$pool/providers/$provider --service-account $sa --admin $admin
END
