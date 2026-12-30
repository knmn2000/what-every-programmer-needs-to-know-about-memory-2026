#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Runs b1 to b4 on Host B (Intel i7-14700K, native Linux) and packs the results.
set -euo pipefail

usage() {
    cat <<'EOF'
usage: ./run_host_b.sh [action] [options]

Without an action: check, build, measure, summarize and bundle. Benchmarks whose
raw CSV already exists are skipped, so rerunning after an interruption resumes.

actions
  --check             report tools, topology and settings; change nothing
  --smoke             small sizes, 3 runs, into a temporary directory
  --bundle            only pack existing results
  --tune-only         save, print and apply the measurement settings, then exit
  --restore           undo --tune-only, or a --tune run that was killed

options
  --bench ID          run one benchmark, for example b1-latency-staircase
  --runs N            runs per configuration (default 11)
  --tune              apply the settings for this run and restore them on exit
  --pcpu N, --ecpu N  CPUs to measure (default: read from /sys/devices)
  --dimm TEXT         memory configuration to record, for example "2x16 GB DDR5-5600"
  --dram-peak-gbs N   theoretical memory peak, if the DIMMs do not run at 5600 MT/s
  --out DIR           results root (default: artifacts/ of the repository)

--tune and --tune-only use sudo to set the performance governor, make transparent
huge pages available on request, and lower perf_event_paranoid to 1 for profiler
captures. Nothing else needs root.
EOF
}

die() { echo "error: $*" >&2; exit 2; }

command_line="run_host_b.sh $*"
cd "$(dirname "${BASH_SOURCE[0]}")"

if [ -e ../.git ]; then artifacts=$(cd .. && pwd)/artifacts; else artifacts=$PWD/artifacts; fi
all_benches="b1-latency-staircase b2-mlp-chains b3-set-conflicts b4-copy-bandwidth b5-translation b6-line-pingpong b13-store-buffer-litmus b16-gemm-stages b17-spsc-stages b18-lookup-stages"
benches=$all_benches
action=run host=host_b runs=11 seed=1 out_root='' tune='' pcpu='' ecpu='' smoke=''
dimm='' dram_peak=''
sysroot=${BENCH_SYSROOT:-} # test seam: a directory holding fake /sys and /proc trees
saved=$PWD/.tune-saved
session=$(date -u +%Y%m%dT%H%M%SZ)

while [ $# -gt 0 ]; do
    case $1 in
        --check | --bundle | --tune-only | --restore) action=${1#--} ;;
        --smoke) smoke=--smoke host=smoke ;;
        --tune) tune=yes ;;
        --bench | --runs | --pcpu | --ecpu | --dimm | --dram-peak-gbs | --out)
            [ $# -ge 2 ] || die "$1 needs a value"
            case $1 in
                --bench) benches=$2 ;;
                --runs) runs=$2 ;;
                --pcpu) pcpu=$2 ;;
                --ecpu) ecpu=$2 ;;
                --dimm) dimm=$2 ;;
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

setting() { cat "$sysroot$1" 2>/dev/null || echo unavailable; }

expand_cpulist() { # 0-3,8 -> 0 1 2 3 8
    local range
    for range in ${1//,/ }; do seq "${range%-*}" "${range#*-}"; done
}

# The first listed CPU that does not share a physical core with CPU 0, which
# handles most interrupts.
pick_cpu() {
    local busy cpu
    busy=" $(expand_cpulist "$(setting /sys/devices/system/cpu/cpu0/topology/thread_siblings_list)" | tr '\n' ' ') "
    for cpu in $(expand_cpulist "$1"); do
        case $busy in *" $cpu "*) ;; *) echo "$cpu"; return ;; esac
    done
    expand_cpulist "$1" | head -1
}

discover_cpus() {
    local pcores ecores
    pcores=$(setting /sys/devices/cpu_core/cpus)
    ecores=$(setting /sys/devices/cpu_atom/cpus)
    if [ "$pcores" != unavailable ] && [ "$ecores" != unavailable ]; then
        cores=pcore,ecore
        pcpu=${pcpu:-$(pick_cpu "$pcores")}
        ecpu=${ecpu:-$(pick_cpu "$ecores")}
    elif [ -n "$smoke" ]; then
        cores=uniform
        ucpu=$(taskset -cp $$ | sed 's/.*: //; s/[-,].*//')
    else
        cores=''
    fi
}

check() {
    local missing='' value cpu
    need() {
        if command -v "$1" >/dev/null; then echo "ok       $1"
        else echo "MISSING  $1: $2"; missing=yes; fi
    }
    require() { # condition status, description, consequence
        if [ "$1" = 0 ]; then echo "ok       $2"
        elif [ -n "$smoke" ]; then echo "warn     $2: $3"
        else echo "MISSING  $2: $3"; missing=yes; fi
    }
    advise() {
        if [ "$1" = 0 ]; then echo "ok       $2"; else echo "warn     $2: $3"; fi
    }
    status() { if "$@" 2>/dev/null; then echo 0; else echo 1; fi; }

    need "${CC:-cc}" "compiles the benchmarks"
    need make "runs the build"
    need python3 "derives the summary files"
    need taskset "pins each run to one core"
    need lscpu "records the processor"
    need tar "packs the results"
    require "$(status test "$(uname -sm)" = 'Linux x86_64')" "native x86-64 Linux" "this script targets Host B"
    require "$(status sh -c '! grep -qi microsoft /proc/version')" "not WSL2" "WSL2 hides huge-page and frequency controls"
    require "$(status grep -q 14700K /proc/cpuinfo)" "Intel i7-14700K" "results here must not be labeled host_b"
    require "$(status test -n "$cores" -a "$cores" != uniform)" "P-core and E-core lists in /sys/devices" "both core types are needed"
    for cpu in $pcpu $ecpu; do
        echo "info     cpu $cpu: SMT siblings $(setting "/sys/devices/system/cpu/cpu$cpu/topology/thread_siblings_list")"
    done

    value=$(setting "/sys/devices/system/cpu/cpu${pcpu:-0}/cpufreq/scaling_governor")
    advise "$(status test "$value" = performance)" "governor is $value" "--tune sets performance"
    value=$(setting /sys/kernel/mm/transparent_hugepage/enabled)
    if [ -n "$tune" ]; then echo "info     THP is $value, and --tune sets madvise"
    else require "$(status test "${value#*\[never\]}" = "$value")" "THP is $value" "b2 and b3 need madvise or always; --tune sets it"; fi
    value=$(setting /proc/sys/kernel/perf_event_paranoid)
    advise "$(status test "$value" -le 1)" "perf_event_paranoid is $value" "only profiler captures need 1 or less, not this run"
    echo "info     intel_pstate/no_turbo is $(setting /sys/devices/system/cpu/intel_pstate/no_turbo), which this script never changes"
    value=$(cut -d' ' -f1 /proc/loadavg)
    advise "$(status test "${value%.*}" -lt 1)" "load average is $value" "close other programs before measuring"
    value=$(awk '/^MemAvailable/ {print int($2 / 1024)}' /proc/meminfo)
    require "$(status test "$value" -ge 1536)" "$value MiB of memory available" "the largest working set is 512 MiB"
    [ ! -e "$saved" ] || echo "warn     $saved exists: settings are still tuned; ./run_host_b.sh --restore undoes them"
    [ -z "$missing" ]
}

write_setting() {
    if [ -w "$1" ]; then echo "$2" >"$1"; else echo "$2" | sudo tee "$1" >/dev/null; fi
}

apply_tuning() {
    local file wanted current
    touch "$saved"
    for file in "$sysroot"/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_governor \
        "$sysroot/sys/kernel/mm/transparent_hugepage/enabled" \
        "$sysroot/proc/sys/kernel/perf_event_paranoid"; do
        [ -e "$file" ] || continue
        case $file in
            */scaling_governor) wanted=performance ;;
            */enabled) wanted=madvise ;;
            *) wanted=1 ;;
        esac
        # The THP file lists every mode and brackets the active one.
        current=$(sed 's/.*\[\(.*\)\].*/\1/' "$file")
        [ "$current" != "$wanted" ] || continue
        echo "tune: $file: $current -> $wanted"
        # An earlier run that was killed already recorded the original value.
        grep -qF "$file"$'\t' "$saved" || printf '%s\t%s\n' "$file" "$current" >>"$saved"
        write_setting "$file" "$wanted"
    done
}

restore_tuning() {
    local file value failed=''
    [ -e "$saved" ] || { echo "nothing to restore"; return; }
    while IFS=$'\t' read -r file value; do
        echo "restore: $file -> $value"
        write_setting "$file" "$value" || failed=yes
    done <"$saved"
    if [ -n "$failed" ]; then
        echo "error: some settings were not restored; rerun ./run_host_b.sh --restore" >&2
        return 1
    fi
    unlink "$saved"
}

keepalive=''
finish() {
    local status=$?
    trap - EXIT
    restore_tuning || status=1
    if [ -n "$keepalive" ]; then kill "$keepalive" 2>/dev/null || true; fi
    exit "$status"
}

git_revision() {
    git -C . rev-parse --short HEAD 2>/dev/null || echo unknown
}

run_bench() {
    local bench=$1 raw=$out/$1.raw.csv partial=$out/$1.raw.csv.partial
    local log=$out/captures/$1.log.txt plan total seq=0 no_header='' core args cpu
    if [ -z "$smoke" ] && [ -e "$raw" ]; then
        echo "$bench: finished earlier, skipping. Delete $raw to repeat it."
        return
    fi
    # shellcheck disable=SC2086 # $smoke is one flag or nothing
    plan=$("build/$bench" --plan --core "$cores" --runs "$runs" --seed "$seed" $smoke)
    total=$(wc -l <<<"$plan")
    echo "$bench: $total processes"
    # shellcheck disable=SC2086
    "build/$bench" --probe-env --host "$host" --core "$cores" --runs "$runs" --seed "$seed" $smoke \
        --note "cpus=P-core ${pcpu:-none}, E-core ${ecpu:-none}${ucpu:+, uniform $ucpu}" \
        --note "dimm=${dimm:-not recorded; rerun with --dimm or --tune}" \
        --note "command_line=$command_line" \
        --note "git_revision=$(git_revision)" \
        --note "source_sha256=$(cat common.h ./*.c | sha256sum | cut -d' ' -f1)" \
        >"$out/$bench.env.json"
    : >"$partial"
    : >"$log"
    while read -r core args; do
        seq=$((seq + 1))
        case $core in pcore) cpu=$pcpu ;; ecore) cpu=$ecpu ;; *) cpu=$ucpu ;; esac
        # shellcheck disable=SC2086 # the plan line is a list of flags
        taskset -c "$cpu" "build/$bench" $args --cpu "$cpu" --host "$host" \
            --run-id "$session-$(printf %05d "$seq")" $no_header >>"$partial" 2>>"$log" </dev/null ||
            die "$bench process $seq failed; see the end of $log"
        no_header=--no-header
        if [ $((seq % 100)) = 0 ]; then echo "$bench: $seq of $total"; fi
    done <<<"$plan"
    mv "$partial" "$raw"
}

bundle() {
    local archive=$out_root/${host}_phase2_artifacts.tar.gz
    ls "$out"/*.raw.csv >/dev/null 2>&1 || die "no finished results in $out"
    # Numeric root ownership keeps the user name out of the archive.
    tar -czf "$archive" --owner=0 --group=0 --numeric-owner --exclude='*.partial' \
        -C "$out_root" "$host"
    echo "bundle: $archive"
    echo "On the machine with the repository: tar -xzf $(basename "$archive") -C artifacts"
}

ucpu=''
discover_cpus
case $action in
    check) check; exit ;;
    bundle) bundle; exit ;;
    tune-only) apply_tuning; echo "undo with: ./run_host_b.sh --restore"; exit ;;
    restore) restore_tuning; exit ;;
esac

check || die "fix the MISSING items above first"
mkdir -p "$out/captures"
make build

if [ -n "$tune" ]; then
    trap finish EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    if [ -z "$sysroot" ]; then
        sudo -v
        # Keeps sudo valid, so the restore on exit never waits for a password.
        while sleep 60; do sudo -n -v || exit; done &
        keepalive=$!
        # Serial numbers and asset tags are left out on purpose.
        dimm=${dimm:-$(sudo dmidecode -t memory 2>/dev/null |
            grep -E '^\s+(Size|Type|Speed|Configured Memory Speed|Rank):' |
            sort | uniq -c | tr -s ' \t\n' ' ' || true)}
    fi
    apply_tuning
fi

for bench in $benches; do run_bench "$bench"; done
lscpu >"$out/captures/lscpu.txt"
/lib64/ld-linux-x86-64.so.2 --list-tunables 2>/dev/null |
    grep -E 'glibc.cpu.x86_(non_temporal|rep_movsb)' >"$out/captures/glibc_memcpy_tunables.txt" || true

sane=yes
python3 summarize.py "$out" --min-runs "$runs" ${dram_peak:+--dram-peak-gbs "$dram_peak"} |
    tee "$out/captures/sanity.txt" || sane=''
bundle
[ -n "$sane" ] || { echo "Some sanity checks failed. Investigate before publishing these numbers." >&2; exit 1; }
