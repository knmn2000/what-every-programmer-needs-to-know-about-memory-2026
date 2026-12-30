// SPDX-License-Identifier: MIT
//
// Shared harness for the cache microbenchmarks: timing, core steering, memory,
// run scheduling, CSV rows and the environment record. Include it first, because
// it selects the feature-test macros.
//
// Each binary measures one configuration per process when a host script drives
// it. `--plan` prints the randomized schedule, so the grid lives only in C.
#ifndef BENCH_COMMON_H
#define BENCH_COMMON_H

#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <inttypes.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <pthread.h>
#include <pthread/qos.h>
#include <sys/sysctl.h>
#elif defined(__linux__)
#include <sched.h>
#else
#error "Supported systems: Linux and macOS"
#endif

#if !defined(__x86_64__) && !defined(__aarch64__)
#error "Supported architectures: x86-64 and ARM64"
#endif

#if defined(__clang__)
#define BENCH_COMPILER __VERSION__
#else
#define BENCH_COMPILER "gcc " __VERSION__
#endif
#ifndef BENCH_CFLAGS
#define BENCH_CFLAGS "unrecorded"
#endif

#define BENCH_LINE 64u
#define BENCH_PREFAULT_STEP 4096u
#define BENCH_HUGE_PAGE ((size_t)2 << 20)
#define BENCH_KIB(n) ((uint64_t)(n) << 10)
#define BENCH_MIB(n) ((uint64_t)(n) << 20)
#define BENCH_COUNT(array) (sizeof(array) / sizeof((array)[0]))
#define BENCH_CSV_HEADER \
    "run_id,bench,host,core_type,variant,param,param_value,metric,unit,run_index,value"

static inline _Noreturn void bench_die(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    fputs("error: ", stderr);
    vfprintf(stderr, format, args);
    fputc('\n', stderr);
    va_end(args);
    exit(2);
}

// ---------------------------------------------------------------- timing

static inline uint64_t bench_now_ns(void)
{
#if defined(__APPLE__)
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#else
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC_RAW, &now);
    return (uint64_t)now.tv_sec * 1000000000u + (uint64_t)now.tv_nsec;
#endif
}

// Forces `value` and all pending stores to exist, so -O3 keeps the timed loop.
static inline void bench_keep(const void *value)
{
    __asm__ volatile("" : : "r"(value) : "memory");
}

// One pass covers the whole working set once.
typedef void (*bench_pass_fn)(void *context, uint64_t passes);

struct bench_sample {
    double ns_per_pass;
    double elapsed_ms;
    long huge_kib;  // transparent huge pages behind the process, Linux only
    bool settled;
};

static inline long bench_huge_kib(void)
{
    long kib = 0;
#if defined(__linux__)
    char line[256];
    FILE *file = fopen("/proc/self/smaps_rollup", "r");
    while (file && fgets(line, sizeof line, file))
        if (sscanf(line, "AnonHugePages: %ld", &kib) == 1)
            break;
    if (file)
        fclose(file);
#endif
    return kib;
}

static inline double bench_time_passes(bench_pass_fn run, void *context,
                                       uint64_t passes)
{
    // Hides the target, so the timed loop is not inlined among other live
    // variables and given spill loads of its own.
    __asm__ volatile("" : "+r"(run));
    uint64_t start = bench_now_ns();
    run(context, passes);
    return (double)(bench_now_ns() - start);
}

// Warms up until two consecutive timings agree within 2%, then takes one fresh
// sample. Reporting the fresh one avoids selecting for agreement.
static inline struct bench_sample bench_measure(bench_pass_fn run, void *context,
                                                bool smoke)
{
    const double sample_ns = smoke ? 4e6 : 20e6;
    const double warm_ns = smoke ? 10e6 : 100e6;
    uint64_t passes = 1;
    double warmed = 0, previous = 0;
    bool settled = false;

    for (int full_samples = 0; !settled;) {
        double elapsed = bench_time_passes(run, context, passes);
        warmed += elapsed;
        if (elapsed < sample_ns) {
            double growth = 1.25 * sample_ns / (elapsed + 1);
            passes = (uint64_t)((double)passes *
                                (growth < 2 ? 2 : growth > 100 ? 100 : growth));
            continue;
        }
        full_samples++;
        double drift = elapsed > previous ? elapsed - previous : previous - elapsed;
        settled = warmed >= warm_ns && drift <= 0.02 * previous;
        if (full_samples >= 5 && warmed >= 10 * warm_ns)
            break;
        previous = elapsed;
    }

    double elapsed = bench_time_passes(run, context, passes);
    return (struct bench_sample){elapsed / (double)passes, elapsed / 1e6,
                                 bench_huge_kib(), settled};
}

// Times a chain of dependent register XORs, which take one cycle each on every
// supported core. ADD is unsuitable: recent Intel P-cores fold immediate adds
// at rename. The best burst excludes interrupts.
static inline double bench_core_ghz(void)
{
    uint64_t best = UINT64_MAX, value = 1, mask = 0x5bd1e995;
    for (int burst = 0; burst < 9; burst++) {
        uint64_t start = bench_now_ns();
        for (int i = 0; i < 1000; i++) {
#if defined(__x86_64__)
            __asm__ volatile(".rept 64\n\txorq %1, %0\n\t.endr"
                             : "+r"(value) : "r"(mask) : "cc");
#else
            __asm__ volatile(".rept 64\n\teor %0, %0, %1\n\t.endr"
                             : "+r"(value) : "r"(mask));
#endif
        }
        uint64_t elapsed = bench_now_ns() - start;
        if (elapsed > 0 && elapsed < best)
            best = elapsed;
    }
    return 64.0 * 1000.0 / (double)best;
}

// ---------------------------------------------------------------- memory

// SplitMix64: one word of state, and every seed is valid.
static inline uint64_t bench_random(uint64_t *state)
{
    uint64_t z = (*state += 0x9e3779b97f4a7c15u);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
    return z ^ (z >> 31);
}

// Writes, because a read fault on anonymous memory maps the shared zero page.
static inline void prefault_write(void *data, size_t bytes)
{
    volatile unsigned char *byte = data;
    for (size_t offset = 0; offset < bytes; offset += BENCH_PREFAULT_STEP)
        byte[offset] = 1;
}

enum bench_pages { BENCH_BASE_PAGES, BENCH_HUGE_PAGES };
#define BENCH_BASE_POLICY "MADV_NOHUGEPAGE on Linux, native 16 KiB on macOS"
#define BENCH_HUGE_POLICY "MADV_HUGEPAGE on Linux, native 16 KiB on macOS"

struct bench_buffer {
    void *data;
    void *mapping;
    size_t mapped_bytes;
};

// Returns prefaulted memory aligned to 2 MiB. The page policy is explicit so
// the system-wide THP default cannot change a result. macOS on ARM64 always
// uses its native 16 KiB pages.
static inline struct bench_buffer bench_alloc(size_t bytes, enum bench_pages pages)
{
    struct bench_buffer buffer = {.mapped_bytes = bytes + 2 * BENCH_HUGE_PAGE};
    buffer.mapping = mmap(NULL, buffer.mapped_bytes, PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANON, -1, 0);
    if (buffer.mapping == MAP_FAILED)
        bench_die("mmap of %zu bytes: %s", bytes, strerror(errno));
    uintptr_t start = (uintptr_t)buffer.mapping + BENCH_HUGE_PAGE - 1;
    buffer.data = (void *)(start & ~(uintptr_t)(BENCH_HUGE_PAGE - 1));
#if defined(__linux__)
    // Fails with EINVAL on kernels without THP, where base pages are the only kind.
    (void)madvise(buffer.mapping, buffer.mapped_bytes,
                  pages == BENCH_HUGE_PAGES ? MADV_HUGEPAGE : MADV_NOHUGEPAGE);
#else
    (void)pages;
#endif
    prefault_write(buffer.data, bytes);
#if defined(__linux__)
    if (pages == BENCH_HUGE_PAGES && bench_huge_kib() == 0)
        bench_die("no transparent huge pages, which this variant needs; set "
                  "/sys/kernel/mm/transparent_hugepage/enabled to madvise");
#endif
    return buffer;
}

static inline void bench_free(struct bench_buffer buffer)
{
    munmap(buffer.mapping, buffer.mapped_bytes);
}

// Links `nodes` pointers, one every `stride` bytes, into a single random cycle.
// Sattolo's shuffle guarantees one cycle; Fisher-Yates would leave short loops.
static inline void bench_build_cycle(void *base, size_t nodes, size_t stride,
                                     uint64_t seed)
{
    if (nodes < 2 || nodes > UINT32_MAX)
        bench_die("a pointer cycle needs 2 to 2^32-1 nodes, not %zu", nodes);
    uint32_t *next = malloc(nodes * sizeof *next);
    if (!next)
        bench_die("out of memory for %zu cycle nodes", nodes);
    for (size_t i = 0; i < nodes; i++)
        next[i] = (uint32_t)i;
    for (size_t i = nodes - 1; i > 0; i--) {
        size_t j = bench_random(&seed) % i;
        uint32_t swapped = next[i];
        next[i] = next[j];
        next[j] = swapped;
    }
    char *node = base;
    for (size_t i = 0; i < nodes; i++)
        *(void **)(node + i * stride) = node + next[i] * stride;
    free(next);
}

// ---------------------------------------------------------------- core steering

static inline int bench_current_cpu(void)
{
#if defined(__APPLE__)
    size_t cpu;
    return pthread_cpu_number_np(&cpu) == 0 ? (int)cpu : -1;
#else
    return sched_getcpu();
#endif
}

#if defined(__linux__)
static inline bool bench_cpulist_contains(const char *list, long cpu)
{
    while (*list) {
        char *end;
        long first = strtol(list, &end, 10), last = first;
        if (end == list)
            return false;
        if (*end == '-')
            last = strtol(end + 1, &end, 10);
        if (cpu >= first && cpu <= last)
            return true;
        list = *end == ',' ? end + 1 : "";
    }
    return false;
}

static inline void bench_steer(const char *core, int cpu)
{
    bool pcore = !strcmp(core, "pcore"), hybrid_label = pcore || !strcmp(core, "ecore");
    if (cpu < 0) {
        if (hybrid_label)
            bench_die("--core %s needs --cpu on Linux, or the label proves nothing", core);
        return;
    }
    if (hybrid_label) {
        const char *path = pcore ? "/sys/devices/cpu_core/cpus" : "/sys/devices/cpu_atom/cpus";
        char list[256] = "";
        FILE *file = fopen(path, "r");
        if (!file)
            fprintf(stderr, "warning: %s is missing, so --core %s is unverified\n", path, core);
        else if (!fgets(list, sizeof list, file) || !bench_cpulist_contains(list, cpu))
            bench_die("cpu %d is not listed in %s", cpu, path);
        if (file)
            fclose(file);
    }
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET((size_t)cpu, &set);
    if (sched_setaffinity(0, sizeof set, &set) != 0)
        bench_die("pinning to cpu %d: %s", cpu, strerror(errno));
}
#else
// Apple Silicon has no hard pinning. BACKGROUND confines a thread to E-cores;
// USER_INTERACTIVE only favors P-cores.
static inline void bench_steer(const char *core, int cpu)
{
    if (cpu >= 0)
        bench_die("macOS cannot pin to a CPU; use --core pcore or --core ecore");
    if (!strcmp(core, "uniform"))
        return;
    qos_class_t qos = !strcmp(core, "pcore") ? QOS_CLASS_USER_INTERACTIVE
                                             : QOS_CLASS_BACKGROUND;
    int status = pthread_set_qos_class_self_np(qos, 0);
    if (status != 0 || qos_class_self() != qos)
        bench_die("setting the QoS class for %s: %s", core, strerror(status));
    // Migration happens when the thread is next scheduled.
    usleep(1000);
}
#endif

// ---------------------------------------------------------------- definitions

struct bench_config {
    const char *variant;
    uint64_t value;
};

struct bench_metric {
    const char *name;
    const char *unit;
    double value;
};

struct bench_result {
    struct bench_metric metrics[2];
    size_t metric_count;
    struct bench_sample sample;
    const char *note;
};

struct bench_options {
    const char *variant;
    const char *core;
    const char *host;
    const char *run_id;
    uint64_t value;
    uint64_t buffer_bytes;
    uint64_t runs;
    uint64_t run_index;
    uint64_t seed;
    int cpu;
    bool smoke;
    bool header;
    bool plan;
    bool probe_env;
};

struct bench_definition {
    const char *id;
    const char *param;       // CSV parameter name
    const char *value_flag;  // command-line flag that sets it
    const struct bench_config *grid;
    size_t grid_count;
    uint64_t smoke_cap;            // largest value under --smoke; 0 means no cap
    uint64_t buffer_bytes;         // nonzero adds --buffer-bytes and labels the variant
    uint64_t smoke_buffer_bytes;
    const char *page_policy;
    struct bench_result (*run)(const struct bench_config *config,
                               const struct bench_options *options, uint64_t seed);
};

// ---------------------------------------------------------------- environment

static inline void bench_env_key(const char *key)
{
    static bool started;
    printf("%s\n  \"%s\": ", started ? "," : "{", key);
    started = true;
}

static inline void bench_env_text(const char *key, const char *text)
{
    bench_env_key(key);
    if (!text) {
        fputs("null", stdout);
        return;
    }
    size_t length = strlen(text);
    while (length > 0 && text[length - 1] == '\n')
        length--;
    putchar('"');
    for (size_t i = 0; i < length; i++) {
        unsigned char c = (unsigned char)text[i];
        if (c == '"' || c == '\\')
            printf("\\%c", c);
        else if (c < 0x20)
            printf("\\u%04x", c);
        else
            putchar(c);
    }
    putchar('"');
}

static inline void bench_env_number(const char *key, uint64_t number)
{
    bench_env_key(key);
    printf("%" PRIu64, number);
}

static inline void bench_env_stream(const char *key, FILE *stream)
{
    char text[16384];
    size_t length = stream ? fread(text, 1, sizeof text - 1, stream) : 0;
    text[length] = '\0';
    bench_env_text(key, length ? text : NULL);
}

static inline void bench_env_command(const char *key, const char *command)
{
    FILE *pipe = popen(command, "r");
    bench_env_stream(key, pipe);
    if (pipe)
        pclose(pipe);
}

#if defined(__linux__)
static inline void bench_env_platform(void)
{
    static const char *const files[][2] = {
        {"pcore_cpus", "/sys/devices/cpu_core/cpus"},
        {"ecore_cpus", "/sys/devices/cpu_atom/cpus"},
        {"smt_active", "/sys/devices/system/cpu/smt/active"},
        {"scaling_driver", "/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver"},
        {"intel_pstate_status", "/sys/devices/system/cpu/intel_pstate/status"},
        {"intel_pstate_no_turbo", "/sys/devices/system/cpu/intel_pstate/no_turbo"},
        {"thp_enabled", "/sys/kernel/mm/transparent_hugepage/enabled"},
        {"thp_defrag", "/sys/kernel/mm/transparent_hugepage/defrag"},
        {"mthp_64k_enabled", "/sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled"},
        {"perf_event_paranoid", "/proc/sys/kernel/perf_event_paranoid"},
    };
    static const char *const commands[][2] = {
        {"cpu_model", "sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | sort -u"},
        {"microcode", "sed -n 's/^microcode[^:]*: //p' /proc/cpuinfo | sort -u"},
        {"governors", "cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor "
                      "2>/dev/null | sort | uniq -c | sed 's/^ *//'"},
        {"energy_preferences", "cat /sys/devices/system/cpu/cpu*/cpufreq/"
                               "energy_performance_preference 2>/dev/null | sort | uniq -c "
                               "| sed 's/^ *//'"},
        {"memory_total", "sed -n 's/^MemTotal: *//p' /proc/meminfo"},
        {"libc", "getconf GNU_LIBC_VERSION 2>/dev/null"},
        {"lscpu", "lscpu 2>/dev/null"},
        {"lscpu_caches", "lscpu -C 2>/dev/null"},
        {"lscpu_topology", "lscpu -e=CPU,CORE,CACHE,ONLINE,MAXMHZ 2>/dev/null"},
    };
    for (size_t i = 0; i < BENCH_COUNT(files); i++) {
        FILE *file = fopen(files[i][1], "r");
        bench_env_stream(files[i][0], file);
        if (file)
            fclose(file);
    }
    for (size_t i = 0; i < BENCH_COUNT(commands); i++)
        bench_env_command(commands[i][0], commands[i][1]);
}
#else
static inline void bench_env_platform(void)
{
    static const char *const strings[] = {
        "machdep.cpu.brand_string", "hw.model", "kern.osproductversion",
        "hw.perflevel0.name", "hw.perflevel1.name",
    };
    static const char *const numbers[] = {
        "hw.cachelinesize", "hw.pagesize", "hw.tbfrequency", "hw.memsize",
        "hw.perflevel0.physicalcpu", "hw.perflevel0.cpusperl2",
        "hw.perflevel0.l1dcachesize", "hw.perflevel0.l1icachesize",
        "hw.perflevel0.l2cachesize",
        "hw.perflevel1.physicalcpu", "hw.perflevel1.cpusperl2",
        "hw.perflevel1.l1dcachesize", "hw.perflevel1.l1icachesize",
        "hw.perflevel1.l2cachesize",
    };
    for (size_t i = 0; i < BENCH_COUNT(strings); i++) {
        char text[256];
        size_t size = sizeof text;
        bool found = sysctlbyname(strings[i], text, &size, NULL, 0) == 0;
        bench_env_text(strings[i], found ? text : NULL);
    }
    for (size_t i = 0; i < BENCH_COUNT(numbers); i++) {
        // The kernel returns 4 or 8 bytes, little-endian, depending on the name.
        uint64_t number = 0;
        size_t size = sizeof number;
        if (sysctlbyname(numbers[i], &number, &size, NULL, 0) == 0)
            bench_env_number(numbers[i], number);
        else
            bench_env_text(numbers[i], NULL);
    }
    bench_env_text("frequency_policy", "macOS offers no control; see the core_clock rows");
}
#endif

// Omits the node name from uname, because artifacts must not name the machine.
static inline void bench_print_env(const struct bench_definition *def,
                                   const struct bench_options *options)
{
    struct utsname system;
    char taken_at[32] = "";
    time_t now = time(NULL);
    if (uname(&system) != 0)
        bench_die("uname: %s", strerror(errno));
    strftime(taken_at, sizeof taken_at, "%Y-%m-%dT%H:%M:%SZ", gmtime(&now));

    bench_env_text("bench", def->id);
    bench_env_text("host", options->host);
    bench_env_text("core_types", options->core);
    bench_env_text("taken_at_utc", taken_at);
    bench_env_text("os", system.sysname);
    bench_env_text("kernel", system.release);
    bench_env_text("architecture", system.machine);
    bench_env_text("compiler", BENCH_COMPILER);
    bench_env_text("compiler_flags", BENCH_CFLAGS);
    bench_env_number("page_bytes", (uint64_t)sysconf(_SC_PAGESIZE));
    bench_env_text("page_policy", def->page_policy);
    bench_env_number("runs_per_configuration", options->runs);
    bench_env_number("base_seed", options->seed);
    if (options->buffer_bytes)
        bench_env_number("buffer_bytes", options->buffer_bytes);
    bench_env_platform();
}

// ---------------------------------------------------------------- command line

static inline _Noreturn void bench_usage(const struct bench_definition *def, int status)
{
    FILE *out = status ? stderr : stdout;
    fprintf(out,
            "usage: %s [options]\n"
            "  %-20s measure this value only\n"
            "  --variant NAME       measure this variant only\n",
            def->id, def->value_flag);
    if (def->buffer_bytes)
        fprintf(out, "  --buffer-bytes N     total bytes chased (default %" PRIu64 ")\n",
                def->buffer_bytes);
    fputs("  --runs N             runs per configuration (default 11, or 3 with --smoke)\n"
          "  --seed N             base seed; run i uses seed + i (default 1)\n"
          "  --core TYPE          pcore, ecore or uniform; --plan takes a comma list\n"
          "  --cpu N              pin to this CPU (Linux only)\n"
          "  --smoke              small sizes and short samples, for build checks only\n"
          "  --plan               print the randomized schedule, one process per line\n"
          "  --run-index N        number of the first run; implies --runs 1\n"
          "  --run-id ID          value for the run_id column\n"
          "  --host NAME          value for the host column\n"
          "  --no-header          omit the CSV header\n"
          "  --probe-env          print the machine record as JSON\n"
          "  --note KEY=VALUE     add an entry to that record; repeatable\n",
          out);
    fputs("variants:", out);
    for (size_t i = 0; i < def->grid_count; i++)
        if (i == 0 || strcmp(def->grid[i].variant, def->grid[i - 1].variant) != 0)
            fprintf(out, " %s", def->grid[i].variant);
    fputc('\n', out);
    exit(status);
}

static inline uint64_t bench_parse_number(const char *flag, const char *text)
{
    char *end;
    errno = 0;
    unsigned long long number = strtoull(text, &end, 10);
    if (errno || end == text || *end || text[0] == '-')
        bench_die("%s needs a non-negative integer, not '%s'", flag, text);
    return number;
}

static inline const char *bench_parse_label(const char *flag, const char *text)
{
    if (!*text || strspn(text, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
                               "0123456789_.-") != strlen(text))
        bench_die("%s accepts letters, digits, '_', '.' and '-', not '%s'", flag, text);
    return text;
}

static inline struct bench_options bench_parse(int argc, char **argv,
                                               const struct bench_definition *def)
{
    struct bench_options options = {
        .core = "uniform", .host = "local", .run_id = "local",
        .seed = 1, .cpu = -1, .header = true,
    };
    for (int i = 1; i < argc; i++) {
        const char *flag = argv[i];
        if (!strcmp(flag, "--help"))
            bench_usage(def, 0);
        else if (!strcmp(flag, "--smoke"))
            options.smoke = true;
        else if (!strcmp(flag, "--plan"))
            options.plan = true;
        else if (!strcmp(flag, "--probe-env"))
            options.probe_env = true;
        else if (!strcmp(flag, "--no-header"))
            options.header = false;
        else if (i + 1 == argc)
            bench_usage(def, 2);
        else if (!strcmp(flag, def->value_flag))
            options.value = bench_parse_number(flag, argv[++i]);
        else if (def->buffer_bytes && !strcmp(flag, "--buffer-bytes"))
            options.buffer_bytes = bench_parse_number(flag, argv[++i]);
        else if (!strcmp(flag, "--variant"))
            options.variant = argv[++i];
        else if (!strcmp(flag, "--runs"))
            options.runs = bench_parse_number(flag, argv[++i]);
        else if (!strcmp(flag, "--run-index"))
            options.run_index = bench_parse_number(flag, argv[++i]);
        else if (!strcmp(flag, "--seed"))
            options.seed = bench_parse_number(flag, argv[++i]);
        else if (!strcmp(flag, "--cpu"))
            options.cpu = (int)bench_parse_number(flag, argv[++i]);
        else if (!strcmp(flag, "--core"))
            options.core = argv[++i];
        else if (!strcmp(flag, "--host"))
            options.host = bench_parse_label(flag, argv[++i]);
        else if (!strcmp(flag, "--run-id"))
            options.run_id = bench_parse_label(flag, argv[++i]);
        else if (!strcmp(flag, "--note"))
            i++;  // read by bench_main, which needs every occurrence
        else
            bench_usage(def, 2);
    }
    if (!options.runs)
        options.runs = options.run_index ? 1 : options.smoke ? 3 : 11;
    if (!options.run_index)
        options.run_index = 1;
    if (!options.buffer_bytes)
        options.buffer_bytes = options.smoke ? def->smoke_buffer_bytes : def->buffer_bytes;
    return options;
}

// ---------------------------------------------------------------- schedule

struct bench_slot {
    uint64_t run_index;
    const char *core;
    struct bench_config config;
};

struct bench_schedule {
    struct bench_slot *slots;
    size_t count;
};

static inline const char *bench_core_type(const char *name, size_t length)
{
    static const char *const types[] = {"pcore", "ecore", "uniform"};
    for (size_t i = 0; i < BENCH_COUNT(types); i++)
        if (strlen(types[i]) == length && !strncmp(types[i], name, length))
            return types[i];
    bench_die("unknown core type in '%s'; use pcore, ecore or uniform", name);
}

// A randomized block design: every run index visits each configuration on each
// core type once, in a fresh order, so slow drift touches all of them alike.
static inline struct bench_schedule bench_plan(const struct bench_definition *def,
                                               const struct bench_options *options)
{
    size_t core_count = 1;
    for (const char *c = options->core; *c; c++)
        core_count += *c == ',';
    struct bench_schedule plan = {0};
    plan.slots = calloc(options->runs * core_count * def->grid_count, sizeof *plan.slots);
    if (!plan.slots)
        bench_die("out of memory for the schedule");

    for (uint64_t run = 0; run < options->runs; run++) {
        uint64_t run_index = options->run_index + run;
        size_t block = plan.count;
        for (const char *core = options->core; core;) {
            size_t length = strcspn(core, ",");
            const char *type = bench_core_type(core, length);
            struct bench_config last = {0};
            for (size_t i = 0; i < def->grid_count; i++) {
                struct bench_config config = def->grid[i];
                if (options->variant && strcmp(options->variant, config.variant) != 0)
                    continue;
                if (options->value)
                    config.value = options->value;
                else if (options->smoke && def->smoke_cap && config.value > def->smoke_cap)
                    config.value = def->smoke_cap;
                if (last.variant && !strcmp(last.variant, config.variant) &&
                    last.value == config.value)
                    continue;
                last = config;
                plan.slots[plan.count++] = (struct bench_slot){run_index, type, config};
            }
            core = core[length] ? core + length + 1 : NULL;
        }
        uint64_t order = options->seed ^ (run_index << 32);
        for (size_t i = plan.count - block; i > 1; i--) {
            struct bench_slot *a = &plan.slots[block + i - 1];
            struct bench_slot *b = &plan.slots[block + bench_random(&order) % i];
            struct bench_slot swapped = *a;
            *a = *b;
            *b = swapped;
        }
    }
    if (!plan.count)
        bench_die("no variant named '%s'; --help lists them", options->variant);
    return plan;
}

// ---------------------------------------------------------------- entry point

static inline void bench_run_slot(const struct bench_definition *def,
                                  const struct bench_options *options,
                                  const struct bench_slot *slot)
{
    uint64_t seed = options->seed + slot->run_index;
    int cpu_before = bench_current_cpu();
    struct bench_result result = def->run(&slot->config, options, seed);
    int cpu_after = bench_current_cpu();

    struct bench_metric rows[BENCH_COUNT(result.metrics) + 1];
    size_t count = result.metric_count;
    memcpy(rows, result.metrics, count * sizeof rows[0]);
    rows[count++] = (struct bench_metric){"core_clock", "GHz", bench_core_ghz()};

    char variant[64];
    if (options->buffer_bytes)
        snprintf(variant, sizeof variant, "%s-%" PRIu64 "MiB", slot->config.variant,
                 options->buffer_bytes >> 20);
    else
        snprintf(variant, sizeof variant, "%s", slot->config.variant);

    for (size_t i = 0; i < count; i++)
        printf("%s,%s,%s,%s,%s,%s,%" PRIu64 ",%s,%s,%" PRIu64 ",%.6f\n",
               options->run_id, def->id, options->host, slot->core, variant, def->param,
               slot->config.value, rows[i].name, rows[i].unit, slot->run_index, rows[i].value);
    fprintf(stderr,
            "%s %s %s %s=%" PRIu64 " seed=%" PRIu64
            " cpu=%d->%d sample_ms=%.1f settled=%s anon_huge_kib=%ld%s%s\n",
            options->run_id, slot->core, variant, def->param, slot->config.value, seed,
            cpu_before, cpu_after, result.sample.elapsed_ms,
            result.sample.settled ? "yes" : "no", result.sample.huge_kib,
            result.note ? " " : "", result.note ? result.note : "");
}

static inline int bench_main(int argc, char **argv, const struct bench_definition *def)
{
    struct bench_options options = bench_parse(argc, argv, def);
    if (options.probe_env) {
        bench_print_env(def, &options);
        for (int i = 1; i + 1 < argc; i++) {
            char *equals = strcmp(argv[i], "--note") ? NULL : strchr(argv[i + 1], '=');
            if (equals) {
                *equals = '\0';
                bench_env_text(bench_parse_label("--note", argv[i + 1]), equals + 1);
            }
        }
        puts("\n}");
    } else {
        struct bench_schedule plan = bench_plan(def, &options);
        if (options.plan) {
            for (size_t i = 0; i < plan.count; i++) {
                const struct bench_slot *slot = &plan.slots[i];
                printf("%s --core %s --run-index %" PRIu64 " --seed %" PRIu64
                       " --variant %s %s %" PRIu64 "%s",
                       slot->core, slot->core, slot->run_index, options.seed,
                       slot->config.variant, def->value_flag, slot->config.value,
                       options.smoke ? " --smoke" : "");
                if (options.buffer_bytes)
                    printf(" --buffer-bytes %" PRIu64, options.buffer_bytes);
                putchar('\n');
            }
        } else {
            if (strchr(options.core, ','))
                bench_die("one process measures one core type; --core lists need --plan");
            bench_steer(options.core, options.cpu);
            if (options.header)
                puts(BENCH_CSV_HEADER);
            for (size_t i = 0; i < plan.count; i++)
                bench_run_slot(def, &options, &plan.slots[i]);
        }
        free(plan.slots);
    }
    if (fflush(stdout) != 0 || ferror(stdout))
        bench_die("writing results: %s", strerror(errno));
    return 0;
}

#endif
