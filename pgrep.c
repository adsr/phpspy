#include "phpspy.h"

#define PHPSPY_PID_STRIKES 2

enum { PID_QUEUED, PID_ATTACHED, PID_FAILED };

typedef struct pid_map {
    pid_t pid;
    int status;
    int fail_count;
    uint32_t gen;
    UT_hash_handle hh;
} pid_map;

static int wait_for_turn(char producer_or_consumer);
static void pgrep_for_pids(void);
static void *run_work_thread(void *arg);
static int queue_pids(FILE *pcmd);
static void init_pgrep_cmd(void);
static void check_pgrep_args(void);
static pid_map *find_pid(pid_t pid);
static void touch_pid(pid_map *e);
static int can_queue_pid(pid_map *e);
static void queue_pid(pid_map *e, pid_t pid);
static pid_map *add_pid(pid_t pid);
static void attach_pid(pid_t pid);
static void detach_pid(pid_t pid, int rv);
static void prune_pids(void);
static void free_pid_map(void);
static void init_work_threads(void);
static void deinit_work_threads(void);
static int block_all_signals(void);
static void handle_signal(int signum);
static void *run_signal_thread(void *arg);

static char *pgrep_cmd = NULL;
static int *queued_pids = NULL;
static pthread_t *work_threads = NULL;
static pthread_t signal_thread;
static int queued_pids_count = 0;
static pid_map *pids = NULL;
static uint32_t pid_gen = 0;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t can_produce = PTHREAD_COND_INITIALIZER;
static pthread_cond_t can_consume = PTHREAD_COND_INITIALIZER;
static int done_pipe[2] = { -1, -1 };

int main_pgrep(void) {
    long i;

    if (opt_num_workers < 1) {
        log_error("Expected max concurrent workers (-T) > 0\n");
        exit(1);
    }

    init_pgrep_cmd();
    check_pgrep_args();

    pthread_create(&signal_thread, NULL, run_signal_thread, NULL);
    block_all_signals();

    init_work_threads();

    for (i = 0; i < opt_num_workers; i++) {
        pthread_create(&work_threads[i], NULL, run_work_thread, (void*)i);
    }

    if (opt_time_limit_ms > 0) {
        alarm(PHPSPY_MAX(1, opt_time_limit_ms / 1000));
    }

    pgrep_for_pids();

    for (i = 0; i < opt_num_workers; i++) {
        pthread_join(work_threads[i], NULL);
    }
    pthread_join(signal_thread, NULL);

    deinit_work_threads();

    free_pid_map();
    free(pgrep_cmd);

    log_error("main_pgrep finished gracefully\n");
    return 0;
}

static int wait_for_turn(char producer_or_consumer) {
    struct timespec timeout;
    pthread_mutex_lock(&mutex);
    while (!done) {
        if (producer_or_consumer == 'p' && queued_pids_count < opt_num_workers) {
            break;
        } else if (queued_pids_count > 0) {
            break;
        }
        clock_gettime(CLOCK_REALTIME, &timeout);
        timeout.tv_sec += 2;
        pthread_cond_timedwait(
            producer_or_consumer == 'p' ? &can_produce : &can_consume,
            &mutex,
            &timeout
        );
    }
    if (done) {
        pthread_mutex_unlock(&mutex);
        return 1;
    }
    return 0;
}

static void pgrep_for_pids(void) {
    FILE *pcmd;
    int found;
    struct timespec timeout;
    while (!done) {
        if (wait_for_turn('p')) break;
        found = 0;
        if ((pcmd = popen(pgrep_cmd, "r")) != NULL) {
            found = queue_pids(pcmd);
            pclose(pcmd);
        }
        if (found > 0) {
            pthread_cond_broadcast(&can_consume);
        } else {
            clock_gettime(CLOCK_REALTIME, &timeout);
            timeout.tv_sec += 2;
            pthread_cond_timedwait(
                &can_produce,
                &mutex,
                &timeout
            );
        }
        pthread_mutex_unlock(&mutex);
    }
}

static void *run_work_thread(void *arg) {
    pid_t pid;
    (void)arg;
    while (!done) {
        if (wait_for_turn('c')) break;
        pid = queued_pids[--queued_pids_count];
        attach_pid(pid);
        pthread_cond_signal(&can_produce);
        pthread_mutex_unlock(&mutex);
        detach_pid(pid, main_pid(pid));
    }
    return NULL;
}

static int queue_pids(FILE *pcmd) {
    char line[64];
    pid_t pid;
    pid_map *e;
    int found;
    found = 0;
    while (fgets(line, sizeof(line), pcmd) != NULL) {
        pid = atoi(line);
        if (pid < 1) continue;
        e = find_pid(pid);
        if (e) touch_pid(e);
        if (e && !can_queue_pid(e)) continue;
        if (queued_pids_count >= opt_num_workers) continue;
        queue_pid(e, pid);
        queued_pids[queued_pids_count++] = pid;
        found += 1;
    }
    prune_pids();
    return found;
}

static void init_pgrep_cmd(void) {
    int rv;
    rv = asprintf(
        &pgrep_cmd,
        "exec pgrep %s%s",
        opt_pgrep_args,
        opt_quiet ? " 2>/dev/null" : ""
    );
    if (rv < 0) {
        errno = ENOMEM;
        log_perror("asprintf");
        exit(1);
    }
}

static void check_pgrep_args(void) {
    FILE *pcmd;
    char buf[4096];
    int status;
    if ((pcmd = popen(pgrep_cmd, "r")) == NULL) {
        log_perror("popen");
        exit(1);
    }
    while (fread(buf, 1, sizeof(buf), pcmd) > 0);
    status = pclose(pcmd);
    // pgrep(1) exit statuses are:
    // 0==match, 1==no match, 2==syntax error, 3==fatal
    if (status < 0 || !WIFEXITED(status) || WEXITSTATUS(status) >= 2) {
        log_error("check_pgrep_args: `%s` failed\n", pgrep_cmd);
        exit(1);
    }
}

static pid_map *find_pid(pid_t pid) {
    pid_map *e;
    HASH_FIND(hh, pids, &pid, sizeof(pid_t), e);
    return e;
}

static void touch_pid(pid_map *e) {
    e->gen = pid_gen;
}

static int can_queue_pid(pid_map *e) {
    if (e->status == PID_QUEUED || e->status == PID_ATTACHED) return 0;
    return e->fail_count < PHPSPY_PID_STRIKES;
}

static void queue_pid(pid_map *e, pid_t pid) {
    if (e == NULL) e = add_pid(pid);
    e->status = PID_QUEUED;
    touch_pid(e);
}

static pid_map *add_pid(pid_t pid) {
    pid_map *e;
    if ((e = calloc(1, sizeof(pid_map))) == NULL) {
        errno = ENOMEM;
        log_perror("calloc");
        exit(1);
    }
    e->pid = pid;
    HASH_ADD(hh, pids, pid, sizeof(pid_t), e);
    return e;
}

static void attach_pid(pid_t pid) {
    find_pid(pid)->status = PID_ATTACHED;
}

static void detach_pid(pid_t pid, int rv) {
    pid_map *e;
    pthread_mutex_lock(&mutex);
    e = find_pid(pid);
    if (rv == PHPSPY_OK) {
        HASH_DEL(pids, e);
        free(e);
    } else {
        // TODO: Distinguish "could not trace" from other errors
        e->fail_count += 1;
        e->status = PID_FAILED;
    }
    pthread_mutex_unlock(&mutex);
}

static void prune_pids(void) {
    pid_map *e, *tmp;
    HASH_ITER(hh, pids, e, tmp) {
        if (e->status != PID_FAILED || e->gen == pid_gen) continue;
        HASH_DEL(pids, e);
        free(e);
    }
    pid_gen += 1;
}

static void free_pid_map(void) {
    pid_map *e, *tmp;
    HASH_ITER(hh, pids, e, tmp) {
        HASH_DEL(pids, e);
        free(e);
    }
}

static void init_work_threads(void) {
    queued_pids = calloc(opt_num_workers, sizeof(int));
    work_threads = calloc(opt_num_workers, sizeof(pthread_t));
    if (!queued_pids || !work_threads) {
        errno = ENOMEM;
        log_perror("calloc");
        exit(1);
    }
    pthread_mutex_init(&mutex, NULL);
    pthread_cond_init(&can_produce, NULL);
    pthread_cond_init(&can_consume, NULL);
}

static void deinit_work_threads(void) {
    free(queued_pids);
    free(work_threads);
    pthread_mutex_destroy(&mutex);
    pthread_cond_destroy(&can_produce);
    pthread_cond_destroy(&can_consume);
}

static int block_all_signals(void) {
    int rv;
    sigset_t set;
    try(rv, sigfillset(&set));
    try(rv, sigprocmask(SIG_BLOCK, &set, NULL));
    return 0;
}

void write_done_pipe(void) {
    int rv, ignore;
    if (done_pipe[1] >= 0) {
        ignore = 1;
        rv = write(done_pipe[1], &ignore, sizeof(int));
    }
    (void)rv;
}

static void handle_signal(int signum) {
    (void)signum;
    write_done_pipe();
}

static void *run_signal_thread(void *arg) {
    int rv, ignore;
    fd_set rfds;
    struct timeval tv;
    struct sigaction sa;

    (void)arg;

    /* Create done_pipe */
    rv = pipe(done_pipe);
    rv = fcntl(done_pipe[1], F_SETFL, O_NONBLOCK);

    /* Install signal handler */
    memset(&sa, 0, sizeof(struct sigaction));
    sa.sa_handler = handle_signal;
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGHUP, &sa, NULL);
    sigaction(SIGALRM, &sa, NULL);
    sa.sa_handler = SIG_IGN;
    sigaction(SIGPIPE, &sa, NULL);

    /* Wait for write on done_pipe from write_done_pipe */
    do {
        FD_ZERO(&rfds);
        FD_SET(done_pipe[0], &rfds);
        tv.tv_sec = 1;
        tv.tv_usec = 0;
        rv = select(done_pipe[0]+1, &rfds, NULL, NULL, &tv);
    } while (rv < 1);

    /* Read pipe for fun */
    rv = read(done_pipe[0], &ignore, sizeof(int));

    /* Set done flag; wake up all threads */
    done = 1;
    pthread_mutex_lock(&mutex);
    pthread_cond_broadcast(&can_consume);
    pthread_cond_broadcast(&can_produce);
    pthread_mutex_unlock(&mutex);

    return NULL;
}
