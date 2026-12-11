#!/usr/bin/env bash
# Local PDF regression test. Run with bash; no Docker, deployment, or
# changes to the authored content or the installed TeX distribution.
# Usage: bash xmScripts/test-comprehensive-pdf.sh [both|integration|baseline]
# Optional: FIRSTSTEPS_ALL=1 also builds every tracked ximera/xourse document.
# Optional: XIMERA_INTEGRATION_DIR / XIMERA_BASELINE_DIR reuse exact checkouts.
# Optional: FIRSTSTEPS_OUTPUT sets the parent directory for test results.
set -euo pipefail

mode="${1:-both}"
case "$mode" in
    both) versions=(baseline integration) ;;
    integration|baseline) versions=("$mode") ;;
    *) echo "Usage: bash $0 [both|integration|baseline]" >&2; exit 2 ;;
esac

SOURCE="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
OUTBASE="${FIRSTSTEPS_OUTPUT:-$HOME/sage-test/firststeps-comparison}"
mkdir -p "$OUTBASE"
ROOT="$(mktemp -d "$OUTBASE/run-XXXXXXXX")"
ROOT="$(realpath "$ROOT")"

BASELINE=590672174f137a913598f78e38df831ec23ff5ba
INTEGRATION=6fe102b48d36f3a63808d0fdb9548ff737273472
REPO=https://github.com/XimeraProject/ximeraLatex.git
AUTHOR_COMMIT="$(git -C "$SOURCE" rev-parse HEAD)"
targets=(aFirstXourse.tex aFirstXourseVariant.tex)
if [[ "${FIRSTSTEPS_ALL:-0}" == 1 ]]; then
    mapfile -t targets < <(git -C "$SOURCE" grep -l -E '^\s*\\documentclass(\[[^]]*\])?\{(ximera|xourse)\}' -- '*.tex')
fi
if (( ${#targets[@]} == 0 )); then
    echo "No Ximera documents found." >&2
    exit 1
fi

printf 'First Steps commit: %s\nResults: %s\n' "$AUTHOR_COMMIT" "$ROOT"
printf 'First Steps commit: %s\n' "$AUTHOR_COMMIT" > "$ROOT/versions.txt"
pdflatex --version > "$ROOT/tex-version.txt"
failures=0

for version in "${versions[@]}"; do
    if [[ "$version" == integration ]]; then
        expected="$INTEGRATION"
        supplied="${XIMERA_INTEGRATION_DIR:-}"
    else
        expected="$BASELINE"
        supplied="${XIMERA_BASELINE_DIR:-}"
    fi
    if [[ -n "$supplied" ]]; then
        classdir="$(realpath "$supplied")"
    else
        classdir="$ROOT/classes-$version"
        git clone --no-checkout "$REPO" "$classdir"
        git -C "$classdir" checkout --detach "$expected"
    fi
    if [[ "$(git -C "$classdir" rev-parse HEAD)" != "$expected" ]]; then
        echo "Incorrect class commit in $classdir; expected $expected" >&2
        exit 1
    fi
    if ! git -C "$classdir" diff --quiet HEAD --; then
        echo "Tracked class files are modified in $classdir" >&2
        exit 1
    fi
    printf '%s: %s (%s)\n' "$version" "$expected" "$classdir" >> "$ROOT/versions.txt"

    # Separate clean source copies for reproducible baseline/candidate builds.
    # Keep generated files and logs outside the working repository.
    src="$ROOT/source-$version"
    mkdir -p "$src" "$ROOT/$version"
    git -C "$SOURCE" archive "$AUTHOR_COMMIT" | tar -x -C "$src"

    for target in "${targets[@]}"; do
        stem="${target%.tex}"
        out="$ROOT/$version/$stem"
        mkdir -p "$(dirname "$out")"
        if (
            cd "$src/$(dirname "$target")"
            export TEXINPUTS="$classdir:$classdir/src/localization//:"
            export LUAINPUTS="$classdir//:"
            echo "ximera.cls: $(kpsewhich ximera.cls)"
            echo "xourse.cls: $(kpsewhich xourse.cls)"
            [[ "$(realpath "$(kpsewhich ximera.cls)")" == "$classdir/ximera.cls" ]] || exit 1
            [[ "$(realpath "$(kpsewhich xourse.cls)")" == "$classdir/xourse.cls" ]] || exit 1
            latexmk -pdf -g -shell-escape -interaction=nonstopmode -halt-on-error -file-line-error "$(basename "$target")" || exit 1
            test -s "$(basename "$stem").pdf" || exit 1
            cp "$(basename "$stem").pdf" "$out.pdf" || exit 1
        ) > "$out.build.log" 2>&1; then
            printf '%s | %s | PASS\n' "$version" "$target" | tee -a "$ROOT/results.txt"
            if command -v pdfinfo >/dev/null; then
                pdfinfo "$out.pdf" | grep -E '^(Pages|Page size|File size|Tagged):' || true
            fi
        else
            printf '%s | %s | FAIL\n' "$version" "$target" | tee -a "$ROOT/results.txt"
            tail -n 60 "$out.build.log"
            failures=$((failures + 1))
        fi
        texlog="$src/$stem.log"
        if [[ -f "$texlog" ]]; then
            cp "$texlog" "$out.latex.log"
        fi
    done
done

echo "===== BUILD SUMMARY ====="
cat "$ROOT/results.txt"
echo "PDFs and logs: $ROOT"
echo "Failures: $failures"
(( failures == 0 ))
