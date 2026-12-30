#!/bin/bash
# SPDX-License-Identifier: MIT
# Runs b1 to b4 on Host A (Apple M3 Pro, macOS) and packs the results.
# Written for bash 3.2, which macOS ships.
set -euo pipefail

usage() {
    cat <<'EOF'
usage: ./run_host_a.sh [action] [options]

Without an action: check, build, measure, summarize and bundle. Benchmarks whose
raw CSV already exists are skipped, so rerunning after an interruption resumes.
Nothing here needs root or changes a system setting.

actions
  --check             report tools, processor and power state
  --smoke             small sizes, 3 runs, into a temporary directory
  --bundle            only pack existing results

options
  --bench ID          run one benchmark, for example b1-latency-staircase
  --runs N            runs per configuration (default 11)
  --dram-peak-gbs N   theoretical memory peak (default 153.6)
  --out DIR           results root (default: artifacts/ of the repository)

macOS cannot pin a thread. P-core runs use QOS_CLASS_USER_INTERACTIVE, and E-core
runs use QOS_CLASS_BACKGROUND, which also lowers the E-core clock. Every process
therefore measures its own clock and reports it as the core_clock metric. To log
the active cluster as well, run this in a second terminal during the measurement:

  sudo powermetrics --samplers cpu_power -i 5000 > powermetrics.txt
EOF
}

die() { echo "error: $*" >&2; exit 2; }

command_line="run_host_a.sh $*"
cd "$(dirname "${BASH_SOURCE[0]}")"

if [ -e ../.git ]; then artifacts=$(cd .. && pwd)/artifacts; else artifacts=$PWD/artifacts; fi
all_benches="b1-latency-staircase b2-mlp-chains b3-set-conflicts b4-copy-bandwidth b5-translation b6-line-pingpong b13-store-buffer-litmus b16-gemm-stages b17-spsc-stages b18-lookup-stages"
benches=$all_benches
action=run host=host_a runs=11 seed=1 cores=pcore,ecore out_root='' smoke='' dram_peak=''
session=$(date -u +%Y%m%dT%H%M%SZ)

while [ $# -gt 0 ]; do
    case $1 in
        --check | --bundle) action=${1#--} ;;
        --smoke) smoke=--smoke host=smoke ;;
        --bench | --runs | --dram-peak-gbs | --out)
            [ $# -ge 2 ] || die "$1 needs a value"
            case $1 in
                --bench) benches=$2 ;;
                --runs) runs=$2 ;;
                --dram-peak-gbs) dram_peak=$2 ;;
                --out) out_root=$2 ;;
            esac
            shift
            ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done

case " $all_benches " in
    *" $benches "*) ;;
    *) die "unknown benchmark '$benches'" ;;
esac
if [ -n "$smoke" ]; then
    runs=3
    out_root=${out_root:-${TMPDIR:-/tmp}/bench_smoke_test}
    case $out_root in "$artifacts"*) die "smoke results must not go under $artifacts" ;; esac
fi
# Paths can contain a user name, which artifacts must not.
[ -z "$out_root" ] || command_line=${command_line//"$out_root"/DIR}
out_root=${out_root:-$artifacts}
out=$out_root/$host

check() {
    local missing='' model load
    need() {
        if command -v "$1" >/dev/null; then echo "ok       $1"
        else echo "MISSING  $1: $2"; missing=yes; fi
    }
    [ "$(uname -s)" = Darwin ] || die "this script needs macOS; use run_host_b.sh on Linux"
    need "${CC:-cc}" "compiles the benchmarks; xcode-select --install provides it"
    need make "runs the build; xcode-select --install provides it"
    need python3 "derives the summary files; xcode-select --install provides it"

    model=$(sysctl -n machdep.cpu.brand_string)
    if [ "$model" = "Apple M3 Pro" ]; then echo "ok       $model"
    elif [ -n "$smoke" ]; then echo "warn     $model is not the Apple M3 Pro of Host A"
    else echo "MISSING  Apple M3 Pro: $model results must not be labeled host_a"; missing=yes; fi
    if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = 1 ]; then
        echo "MISSING  native ARM64 shell: Rosetta would build x86-64 binaries"; missing=yes
    fi
    if pmset -g batt | grep -q "AC Power"; then echo "ok       on AC power"
    else echo "warn     on battery: connect power before measuring"; fi
    if pmset -g | grep -Eq 'lowpowermode +1'; then echo "warn     Low Power Mode is on: turn it off"; fi
    load=$(sysctl -n vm.loadavg | awk '{print $2}')
    if [ "${load%.*}" -lt 2 ]; then echo "ok       load average is $load"
    else echo "warn     load average is $load: close other programs before measuring"; fi
    [ -z "$missing" ]
}

git_revision() {
    git -C . rev-parse --short HEAD 2>/dev/null || echo unknown
}

run_bench() {
    local bench=$1 raw=$out/$1.raw.csv partial=$out/$1.raw.csv.partial
    local log=$out/captures/$1.log.txt plan total seq=0 no_header='' core args
    if [ -z "$smoke" ] && [ -e "$raw" ]; then
        echo "$bench: finished earlier, skipping. Delete $raw to repeat it."
        return
    fi
    # shellcheck disable=SC2086 # $smoke is one flag or nothing
    plan=$("build/$bench" --plan --core "$cores" --runs "$runs" --seed "$seed" $smoke)
    total=$(wc -l <<<"$plan" | tr -d ' ')
    echo "$bench: $total processes"
    # shellcheck disable=SC2086
    "build/$bench" --probe-env --host "$host" --core "$cores" --runs "$runs" --seed "$seed" $smoke \
        --note "dimm=$(system_profiler SPMemoryDataType 2>/dev/null | grep -E 'Memory|Type' | tr -s ' \n' ' ')" \
        --note "command_line=$command_line" \
        --note "git_revision=$(git_revision)" \
        --note "source_sha256=$(cat common.h ./*.c | shasum -a 256 | cut -d' ' -f1)" \
        >"$out/$bench.env.json"
    : >"$partial"
    : >"$log"
    while read -r core args; do
        seq=$((seq + 1))
        # shellcheck disable=SC2086 # the plan line is a list of flags
        "build/$bench" $args --host "$host" \
            --run-id "$session-$(printf %05d "$seq")" $no_header >>"$partial" 2>>"$log" </dev/null ||
            die "$bench process $seq ($core) failed; see the end of $log"
        no_header=--no-header
        if [ $((seq % 100)) = 0 ]; then echo "$bench: $seq of $total"; fi
    done <<<"$plan"
    mv "$partial" "$raw"
}

bundle() {
    local archive=$out_root/${host}_phase2_artifacts.tar.gz
    ls "$out"/*.raw.csv >/dev/null 2>&1 || die "no finished results in $out"
    # Numeric root ownership keeps the user name out of the archive. COPYFILE_DISABLE
    # leaves out macOS metadata files.
    COPYFILE_DISABLE=1 tar -czf "$archive" --uid 0 --gid 0 --uname '' --gname '' \
        --exclude '*.partial' -C "$out_root" "$host"
    echo "bundle: $archive"
    echo "On the machine with the repository: tar -xzf $(basename "$archive") -C artifacts"
}

case $action in
    check) check; exit ;;
    bundle) bundle; exit ;;
esac

check || die "fix the MISSING items above first"
mkdir -p "$out/captures"
make build
caffeinate -i -w $$ & # keeps the Mac awake until this script exits

for bench in $benches; do run_bench "$bench"; done
sysctl hw machdep.cpu >"$out/captures/sysctl.txt"

sane=yes
python3 summarize.py "$out" --min-runs "$runs" ${dram_peak:+--dram-peak-gbs "$dram_peak"} |
    tee "$out/captures/sanity.txt" || sane=''
bundle
[ -n "$sane" ] || { echo "Some sanity checks failed. Investigate before publishing these numbers." >&2; exit 1; }
