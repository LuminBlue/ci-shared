#!/usr/bin/env bash
# 共通設定原本（sync/files/<profile>/）を同期先リポジトリへ配布し、Draft PR を作成するスクリプト
set -euo pipefail

OWNER="LuminBlue"
BRANCH="chore/sync-ci-shared"
DRY_RUN=true
CREATE_PR=false
WORKDIR=""

usage() {
  cat <<'EOF'
Usage: sync/sync.sh [--apply] [--pr] [--workdir <dir>]

Options:
  --apply          変更をコミット・push する（未指定時は差分表示のみ）
  --pr             --apply 時に Draft PR を作成する
  --workdir <dir>  既存クローンまたは一時クローン先ディレクトリ
  -h, --help       このヘルプを表示する
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply)
      DRY_RUN=false
      shift
      ;;
    --pr)
      CREATE_PR=true
      shift
      ;;
    --workdir)
      WORKDIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: 不明なオプションです: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPOS_FILE="${SCRIPT_DIR}/repos.txt"
FILES_ROOT="${SCRIPT_DIR}/files"

if [ ! -f "$REPOS_FILE" ]; then
  echo "ERROR: repos.txt が見つかりません: $REPOS_FILE" >&2
  exit 1
fi

TOTAL=0
SYNCED=0
CHANGED=0
FAILED=0

cleanup_dirs=()
cleanup() {
  for d in "${cleanup_dirs[@]:-}"; do
    if [ -n "$d" ] && [ -d "$d" ]; then
      rm -rf "$d"
    fi
  done
}
trap cleanup EXIT

while IFS= read -r raw_line || [ -n "$raw_line" ]; do
  # CR 除去とコメント・空行スキップ
  line="${raw_line%$'\r'}"
  case "$line" in
    ""|\#*) continue ;;
  esac

  read -r repo profile extra <<< "$line"
  if [ -z "${repo:-}" ] || [ -z "${profile:-}" ] || [ -n "${extra:-}" ]; then
    echo "ERROR: repos.txt の書式が不正です: $line" >&2
    FAILED=$((FAILED + 1))
    continue
  fi

  src_dir="${FILES_ROOT}/${profile}"
  if [ ! -d "$src_dir" ]; then
    echo "ERROR: プロファイル '${profile}' の原本がありません: $src_dir" >&2
    FAILED=$((FAILED + 1))
    continue
  fi

  TOTAL=$((TOTAL + 1))
  repo_full="${OWNER}/${repo}"
  echo "=== ${repo_full} (profile: ${profile}) ==="

  if [ -n "$WORKDIR" ] && [ -d "${WORKDIR}/${repo}/.git" ]; then
    repo_dir="${WORKDIR}/${repo}"
  else
    tmp_dir="$(mktemp -d)"
    cleanup_dirs+=("$tmp_dir")
    repo_dir="${tmp_dir}/${repo}"
    if ! gh repo clone "$repo_full" "$repo_dir" -- --depth=1 >/dev/null 2>&1; then
      echo "ERROR: clone に失敗しました: ${repo_full}" >&2
      FAILED=$((FAILED + 1))
      continue
    fi
  fi

  changed_paths=()
  while IFS= read -r -d '' src_file; do
    rel_path="${src_file#"${src_dir}/"}"
    dst_file="${repo_dir}/${rel_path}"
    mkdir -p "$(dirname "$dst_file")"
    if [ ! -f "$dst_file" ] || ! cmp -s "$src_file" "$dst_file"; then
      changed_paths+=("$rel_path")
      if [ "$DRY_RUN" = true ]; then
        echo "  [DIFF] ${rel_path}"
      else
        cp "$src_file" "$dst_file"
        echo "  [COPY] ${rel_path}"
      fi
    fi
  done < <(find "$src_dir" -type f -print0 | sort -z)

  if [ "${#changed_paths[@]}" -eq 0 ]; then
    echo "  [OK] 差分なし"
    SYNCED=$((SYNCED + 1))
    continue
  fi

  CHANGED=$((CHANGED + 1))
  if [ "$DRY_RUN" = true ]; then
    continue
  fi

  pushd "$repo_dir" >/dev/null
  git checkout -B "$BRANCH" origin/main >/dev/null 2>&1 || git checkout -B "$BRANCH"
  git add -- "${changed_paths[@]}"

  if command -v gh >/dev/null 2>&1 && gh actions-lock --help >/dev/null 2>&1; then
    gh actions-lock
    if [ -f .github/workflows/actions.lock ]; then
      git add -- .github/workflows/actions.lock
      changed_paths+=(".github/workflows/actions.lock")
    fi
  fi

  git commit -m "ci: LuminBlue/ci-shared から共通 CI 設定を同期"
  git push -u origin "$BRANCH" --force-with-lease

  if [ "$CREATE_PR" = true ]; then
    existing_pr="$(gh pr list --repo "$repo_full" --head "$BRANCH" --state open --json url --jq '.[0].url // empty')"
    if [ -n "$existing_pr" ]; then
      echo "  [PR] 既存 PR を更新しました: ${existing_pr}"
    else
      body_file="$(mktemp)"
      {
        echo "LuminBlue/ci-shared の共通 CI 設定（profile: \`${profile}\`）を同期しました。"
        echo ""
        echo "変更ファイル:"
        for p in "${changed_paths[@]}"; do
          echo "- \`${p}\`"
        done
      } > "$body_file"
      if pr_url="$(gh pr create --draft \
        --repo "$repo_full" \
        --base main \
        --head "$BRANCH" \
        --title "ci: LuminBlue/ci-shared から共通 CI 設定を同期" \
        --body-file "$body_file")"; then
        echo "  [PR] Draft PR を作成しました: ${pr_url}"
      else
        echo "ERROR: Draft PR の作成に失敗しました: ${repo_full}" >&2
        FAILED=$((FAILED + 1))
      fi
      rm -f "$body_file"
    fi
  fi
  popd >/dev/null
done < "$REPOS_FILE"

echo ""
echo "サマリ: 合計=${TOTAL}, 差分なし=${SYNCED}, 差分あり=${CHANGED}, 失敗=${FAILED}"
[ "$FAILED" -eq 0 ]
