default:
    @just --list

# Run unit tests
[group('ci')]
test:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v node >/dev/null 2>&1 || { echo "Missing prerequisite: node (install Node >=20)" >&2; exit 1; }
    node --test

# Lint GitHub Actions workflow files with actionlint
[group('ci')]
lint-workflows:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v actionlint >/dev/null 2>&1 || { echo "Missing prerequisite: actionlint (brew install actionlint)" >&2; exit 1; }
    command -v shellcheck >/dev/null 2>&1 || { echo "Missing prerequisite: shellcheck (brew install shellcheck)" >&2; exit 1; }
    actionlint

# Shellcheck embedded bash steps inside action.yml
[group('ci')]
lint-action-bash:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v shellcheck >/dev/null 2>&1 || { echo "Missing prerequisite: shellcheck (brew install shellcheck)" >&2; exit 1; }
    tmp_dir="$(mktemp -d)"
    trap 'rm -rf "$tmp_dir"' EXIT
    rc=0
    if command -v yq >/dev/null 2>&1; then
        if yq -r '.runs.steps | length' action.yml >/dev/null 2>&1; then
            yq_cmd=(yq -r)
        else
            yq_cmd=(yq)
        fi
        count="$("${yq_cmd[@]}" '.runs.steps | length' action.yml)"
        for i in $(seq 0 $((count - 1))); do
            shell="$("${yq_cmd[@]}" ".runs.steps[$i].shell // \"\"" action.yml)"
            [ "$shell" = "bash" ] || continue
            name="$("${yq_cmd[@]}" ".runs.steps[$i].name // \"\"" action.yml)"
            step_file="${tmp_dir}/step-${i}.sh"
            { echo '#!/usr/bin/env bash'; "${yq_cmd[@]}" ".runs.steps[$i].run" action.yml; } \
                | sed 's/[$][{][{][^}]*[}][}]/EXPR/g' >"$step_file"
            if ! shellcheck -S warning "$step_file"; then
                echo "## shellcheck findings in step: $name"
                rc=1
            fi
        done
    elif command -v ruby >/dev/null 2>&1; then
        # Fallback to Ruby's stdlib YAML parser when yq is not installed locally.
        steps_file="${tmp_dir}/steps.txt"
        ruby -ryaml -e 'd = YAML.load_file("action.yml"); d["runs"]["steps"].each_with_index { |s, i| puts i if s["shell"] == "bash" }' >"$steps_file"
        while IFS= read -r i; do
            name="$(ruby -ryaml -e 'd = YAML.load_file("action.yml"); puts(d["runs"]["steps"][ARGV[0].to_i]["name"] || "")' "$i")"
            step_file="${tmp_dir}/step-${i}.sh"
            {
                echo '#!/usr/bin/env bash'
                ruby -ryaml -e 'd = YAML.load_file("action.yml"); puts(d["runs"]["steps"][ARGV[0].to_i]["run"] || "")' "$i"
            } | sed 's/[$][{][{][^}]*[}][}]/EXPR/g' >"$step_file"
            if ! shellcheck -S warning "$step_file"; then
                echo "## shellcheck findings in step: $name"
                rc=1
            fi
        done <"$steps_file"
    else
        echo "Missing prerequisite: yq (brew install yq) or ruby" >&2
        exit 1
    fi
    exit "$rc"

# Run local CI parity checks for the current OS (override via LOCAL_CI_OS_OVERRIDE=Linux|Darwin; pass --dry-run to preview)
[group('workflow')]
[positional-arguments]
ci-local *args:
    #!/usr/bin/env bash
    set -euo pipefail
    dry_run=0
    for arg in "$@"; do
        case "$arg" in
            --dry-run) dry_run=1 ;;
            *) echo "Unknown option for ci-local: $arg (supported: --dry-run)" >&2; exit 2 ;;
        esac
    done
    raw_os="${LOCAL_CI_OS_OVERRIDE:-$(uname -s)}"
    case "$raw_os" in
        Darwin|darwin|macOS|macos) target_os="macos" ;;
        Linux|linux)               target_os="linux" ;;
        *) echo "Unsupported OS for ci-local: ${raw_os}" >&2; exit 1 ;;
    esac

    echo "[ci-local] target_os=${target_os} (portable suite)"
    steps=(
        "just test"
        "just lint-workflows"
        "just lint-action-bash"
    )
    for step in "${steps[@]}"; do
        echo "+ $step"
        if [ "$dry_run" -eq 0 ]; then
            eval "$step"
        fi
    done
