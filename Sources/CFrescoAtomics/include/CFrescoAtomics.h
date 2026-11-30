#ifndef CFRESCO_ATOMICS_H
#define CFRESCO_ATOMICS_H

#include <stdatomic.h>
#include <stdint.h>

typedef struct {
    _Atomic int64_t value;
} FrescoAtomicI64;

static inline void fresco_atomic_i64_init(FrescoAtomicI64 *a, int64_t v) {
    atomic_init(&a->value, v);
}

static inline int64_t fresco_atomic_i64_load_acquire(const FrescoAtomicI64 *a) {
    return atomic_load_explicit((_Atomic int64_t *)&a->value, memory_order_acquire);
}

static inline int64_t fresco_atomic_i64_load_relaxed(const FrescoAtomicI64 *a) {
    return atomic_load_explicit((_Atomic int64_t *)&a->value, memory_order_relaxed);
}

static inline void fresco_atomic_i64_store_release(FrescoAtomicI64 *a, int64_t v) {
    atomic_store_explicit(&a->value, v, memory_order_release);
}

static inline void fresco_atomic_i64_store_relaxed(FrescoAtomicI64 *a, int64_t v) {
    atomic_store_explicit(&a->value, v, memory_order_relaxed);
}

static inline int64_t fresco_atomic_i64_fetch_add(FrescoAtomicI64 *a, int64_t delta) {
    return atomic_fetch_add_explicit(&a->value, delta, memory_order_acq_rel);
}

#endif
