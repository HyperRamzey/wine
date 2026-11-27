#include <windows.h>
#include <stdio.h>
#include <process.h>

#define NUM_THREADS 16
#define NUM_CYCLES 5000

struct my_srw {
    short exclusive_waiters;
    unsigned short owners;
};

void my_acquire_exclusive(struct my_srw *s) {
    union { struct my_srw s; LONG l; } old, new;

    /* Fast path */
    old.s = *s;
    if (!old.s.owners && !(old.s.exclusive_waiters & 1)) {
        new = old;
        new.s.owners = 1;
        new.s.exclusive_waiters |= 1;
        if (InterlockedCompareExchange((LONG*)s, new.l, old.l) == old.l)
            return;
    }

    __atomic_fetch_add(&s->exclusive_waiters, 2, __ATOMIC_SEQ_CST);

    for (;;) {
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

void my_release_exclusive(struct my_srw *s) {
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

void my_acquire_shared(struct my_srw *s) {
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

void my_release_shared(struct my_srw *s) {
    union { struct my_srw s; LONG l; } old, new;

    do {
        old.s = *s;
        new = old;
        --new.s.owners;
    } while (InterlockedCompareExchange((LONG*)s, new.l, old.l) != old.l);

    if (!new.s.owners) {
        if (new.s.exclusive_waiters)
            WakeByAddressSingle(&s->owners);
        else
            WakeByAddressAll(s);
    }
}

// Test harness
struct pool {
    volatile LONG active;
    volatile LONG cycle_count;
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
    LONG last_cycle = -1;

    while (!pool->stop) {
        int slot = pool->active;
        my_acquire_shared(&pool->locks[slot]);
        my_release_shared(&pool->locks[slot]);

        // simulate small task execution
        InterlockedIncrement(&pool->cycle_count);

        // wait for active to change to prevent busy-spinning on same slot
        while (pool->active == slot && !pool->stop) {
            YieldProcessor();
        }
    }
    return 0;
}

int main() {
    struct pool p;
    memset(&p, 0, sizeof(p));

    // Lock slot 0 exclusive initially
    my_acquire_exclusive(&p.locks[0]);

    HANDLE threads[NUM_THREADS];
    struct thread_info ti[NUM_THREADS];
    for (int i = 0; i < NUM_THREADS; i++) {
        ti[i].p = &p;
        ti[i].id = i;
        threads[i] = (HANDLE)_beginthreadex(NULL, 0, worker, &ti[i], 0, NULL);
    }

    Sleep(50); // let workers block on slot 0

    printf("Starting %d cycles...\n", NUM_CYCLES);
    for (int iter = 0; iter < NUM_CYCLES; iter++) {
        int old_slot = p.active;
        int new_slot = 1 - old_slot;

        my_acquire_exclusive(&p.locks[new_slot]);
        p.active = new_slot;
        my_release_exclusive(&p.locks[old_slot]);

        // wait for all 16 workers
        LONG expected = (iter + 1) * NUM_THREADS;
        int spins = 0;
        while (p.cycle_count < expected) {
            Sleep(1);
            if (++spins > 3000) {
                printf("TIMEOUT at iter %d! cycle_count=%ld, expected=%ld\n", iter, p.cycle_count, expected);
                ExitProcess(1);
            }
        }
    }

    printf("SUCCESS! %d cycles completed without deadlock!\n", NUM_CYCLES);
    p.stop = 1;
    my_release_exclusive(&p.locks[p.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 5000);
    return 0;
}
