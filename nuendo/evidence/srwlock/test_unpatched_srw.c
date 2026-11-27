#include <windows.h>
#include <stdio.h>
#include <process.h>

#define NUM_THREADS 16
#define NUM_CYCLES 5000

struct my_srw {
    short exclusive_waiters;
    unsigned short owners;
};

// CURRENT WINE IMPLEMENTATION (UNPATCHED)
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

    // Current Wine ONLY wakes &s->owners!
    if (!new.s.owners)
        WakeByAddressSingle(&s->owners);
}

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

    while (!pool->stop) {
        int slot = pool->active;
        wine_acquire_shared(&pool->locks[slot]);
        wine_release_shared(&pool->locks[slot]);

        InterlockedIncrement(&pool->cycle_count);

        while (pool->active == slot && !pool->stop) {
            YieldProcessor();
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

    printf("Testing UNPATCHED Wine SRWLock (%d cycles)...\n", NUM_CYCLES);
    for (int iter = 0; iter < NUM_CYCLES; iter++) {
        int old_slot = p.active;
        int new_slot = 1 - old_slot;

        wine_acquire_exclusive(&p.locks[new_slot]);
        p.active = new_slot;
        wine_release_exclusive(&p.locks[old_slot]);

        LONG expected = (iter + 1) * NUM_THREADS;
        int spins = 0;
        while (p.cycle_count < expected) {
            Sleep(1);
            if (++spins > 3000) {
                printf("DEADLOCK at iter %d! cycle_count=%ld, expected=%ld\n", iter, p.cycle_count, expected);
                printf("Lock 0: exclusive_waiters=%d, owners=%d\n", p.locks[0].exclusive_waiters, p.locks[0].owners);
                printf("Lock 1: exclusive_waiters=%d, owners=%d\n", p.locks[1].exclusive_waiters, p.locks[1].owners);
                ExitProcess(1);
            }
        }
    }

    printf("SUCCESS! %d cycles completed.\n", NUM_CYCLES);
    p.stop = 1;
    wine_release_exclusive(&p.locks[p.active]);
    WaitForMultipleObjects(NUM_THREADS, threads, TRUE, 5000);
    return 0;
}
