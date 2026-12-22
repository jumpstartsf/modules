# Loaded by every terminal in the dev container, and by `dev`.
# Shared defaults come from .env.example; your own values in .env win.
# To add an alias or a setting for everyone, add it here.
set -a
. "$REPO_ROOT/.env.example"
[ ! -f "$REPO_ROOT/.env" ] || . "$REPO_ROOT/.env"
set +a
