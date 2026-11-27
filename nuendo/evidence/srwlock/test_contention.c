#include <windows.h>
#include <stdio.h>
#include <process.h>

#define NUM_THREADS 16

struct my_srw {
    short exclusive_waiters;
    unsigned short owners;
};

void wine_acquire_exclusive(struct my_srw *s) {
    __atomic_fetch_add(&s->exclusive_waiters, 2, __ATOMIC_SEQ_CST);

    for (;;) {
        union { struct my_srw s; LONG l; } old, new;
        BOOL wait;
        do {
            old.s = *s;
            new = old;

            if (!old.s.owners) {
                new.s.owners = 1;
                new.s.exclusive_waiters -= 2;
                new.s.exclusive_waiters |= 1;
                wait = FALSE;
            } else {
                wait = TRUE;
            }
        } while (InterlockedCompareExchange((LONG*)s, new.l, old.l) != old.l);

        if (!wait) return;
        WaitOnAddress(&s->owners, &new.s.owners, sizeof(short), INFINITE);
    }
}

void wine_release_exclusive(struct my_srw *s) {
    union { struct my_srw s; LONG l; } old, new;

    do {
        old.s = *s;
        new = old;
        new.s.owners = 0;
        new.s.exclusive_waiters &= ~1;
    } while (InterlockedCompareExchange((LONG*)s, new.l, old.l) != old.l);

    if (new.s.exclusive_waiters)
        WakeByAddressSingle(&s->owners);
    else
        WakeByAddressAll(s);
}

void wine_acquire_shared(struct my_srw *s) {
    for (;;) {
        union { struct my_srw s; LONG l; } old, new;
        BOOL wait;

        do {
            old.s = *s;
            new = old;

            if (!old.s.exclusive_waiters) {
                ++new.s.owners;
                wait = FALSE;
            } else {
                wait = TRUE;
            }
        } while (InterlockedCompareExchange((LONG*)s, new.l, old.l) != old.l);

        if (!wait) return;
        WaitOnAddress(s, &new.s, sizeof(struct my_srw), INFINITE);
    }
}

void wine_release_shared(struct my_srw *s) {
    union { struct my_srw s; LONG l; } old, new;

    do {
        old.s = *s;
        new = old;
        --new.s.owners;
    } while (InterlockedCompareExchange((LONG*)s, new.l, old.l) != old.l);

    if (!new.s.owners)
        WakeByAddressSingle(&s->owners);
}

struct pool {
    volatile LONG active;
    volatile LONG tasks_available;
    volatile LONG completed;
    volatile LONG stop;
    struct my_srw locks[2];
};

struct thread_info {
    struct pool *p;
    int id;
};

unsigned __stdcall worker(void *p) {
    struct thread_info *ti = (struct thread_info *)p;
    struct pool *pool = ti->p;

    while (!pool->stop) {
        int slot = pool->active;
        wine_acquire_shared(&pool->locks[slot]);
        wine_release_shared(&pool->locks[slot]);

        if (pool->tasks_available) {
            InterlockedIncrement(&pool->completed);
        }
    }
    return 0;
}

int main() {
    struct pool p;
    memset(&p, 0, sizeof(p));

    wine_acquire_exclusive(&p.locks[0]);

    HANDLE threads[NUM_THREADS];
    struct thread_info ti[NUM_THREADS];
    for (int i = 0; i < NUM_THREADS; i++) {
        ti[i].p = &p;
        ti[i].id = i;
        threads[i] = (HANDLE)_beginthreadex(NULL, 0, worker, &ti[i], 0, NULL);
    }

    Sleep(50);

    printf("Starting contention test...\n");
    for (int iter = 0; iter < 500; iter++) {
        int old_slot = p.active;
        int new_slot = 1 - old_slot;

        wine_acquire_exclusive(&p.locks[new_slot]);
        p.tasks_available = 1;
        p.active = new_slot;
        wine_release_exclusive(&p.locks[old_slot]);

        // wait for at least 16 tasks
        LONG target = p.completed + 16;
        int spins = 0;
        while (p.completed < target) {
            Sleep(1);
            if (++spins > 2000) {
                printf("FREEZE at iter %d! completed=%ld, target=%ld\n", iter, p.completed, target);
                printf("Lock 0: exclusive_waiters=%d, owners=%d\n", p.locks[0].exclusive_waiters, p.locks[0].owners);
                printf("Lock 1: exclusive_waiters=%d, owners=%d\n", p.locks[1].exclusive_waiters, p.locks[1].owners);
                ExitProcess(1);
            }
        }
        p.tasks_available = 0;
    }

    printf("SUCCESS!\n");
    p.stop = 1;
    wine_release_exclusive(&p.locks[p.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 5000);
    return 0;
}
