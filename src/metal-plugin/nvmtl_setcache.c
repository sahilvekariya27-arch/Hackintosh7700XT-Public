// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
/* Our code (Vermilion, RX 7900 XT), included by nvmtl_vk.c at this exact place (one translation unit with the plugin;
   definitions keep their order): descriptor-set helpers of nvmtl_snapshot_set_c: the content cache (NVMTL_SETCACHE,
   refuted) and the pipeline-read fast-path gate (NVMTL_FASTGATE, shipped in nvrm610.conf). */
// Drag lag (NVMTL_SETCACHE=1): sets made earlier in this command buffer, keyed by what they hold. Core Animation alternates
// between a few samplers, textures and pipelines; a set with the same contents for every binding the pipeline reads is
// bound again instead of written anew. Sets and the bind table live until the command buffer retires, together.
static int nvmtl_setcache_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_SETCACHE"); on = e && *e == '1' && !nvmtl_dynbuf();
        nvlog("vk: descriptor set content cache %s (NVMTL_SETCACHE=%s)", on ? "ON" : "off", e ? e : "unset"); }
    return on;
}
// WP5 (NVMTL_FASTGATE=1): the buffer-only fast path also takes a draw whose changed bindings this pipeline does not read
// (or the last set does not cover as storage); they leave the set's coverage. With bindless textures every texture
// change used to force a new set. Off when DYNBUF or SETCACHE is on.
static int nvmtl_fastgate_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("NVMTL_FASTGATE"); on = e && e[0] == '1' && !nvmtl_dynbuf() && !nvmtl_setcache_on();
                  nvlog("descriptor fast-path gate by pipeline reads %s (NVMTL_FASTGATE)", on ? "ON" : "off"); }
    return on;
}
// One candidate per lookup for small, alternating graphics sets. The index
// never establishes identity. Compare every binding, then validate liveness
// and address page in the caller. A collision is an ordinary miss.
static int nvmtl_rx_set_index(const nvmtl_bindtable *t, uint32_t which, const uint64_t *pm)
{
    _Static_assert(NVMTL_ADDRESS_BINDING == 192, "update small set indexing");
    if (pm[3] & ~1ull) return -1;
    unsigned n = 0;
    uintptr_t h = pm[3];
    for (unsigned w = 0; w < 3; ++w) {
        for (uint64_t b = pm[w]; b; b &= b - 1) {
            if (++n > 8) return -1;
            unsigned i = w * 64 + (unsigned)__builtin_ctzll(b);
            const nvmtl_slot *sl = &t->s[which][i];
            if (!sl->h || sl->kind == NVMTL_SLOT_TEXBUF) return -1;
            h = (h * 33u) ^ ((uintptr_t)sl->h + sl->off + i);
        }
    }
    h ^= h >> 16;
    h ^= h >> 8;
    h ^= h >> 4;
    return n ? (int)(h % NVMTL_SETCACHE_N) : -1;
}
// A cached set that holds the current contents of every binding in pm; *match gets the bindings of that set that still
// hold the current contents (its coverage from now on).
static const struct nvmtl_setkey *nvmtl_setcache_find(const nvmtl_bindtable *t, uint32_t which, const uint64_t *pm, const uint64_t *tb,
                                                      uint64_t match[4], int direct)
{
    uint32_t start = direct >= 0 ? (uint32_t)direct : 0;
    uint32_t end = direct >= 0 ? start + 1 : t->nkey[which];
    for (uint32_t e = start; e < end && e < NVMTL_SETCACHE_N; e++) {
        const struct nvmtl_setkey *k = &t->key[which][e];
        if (direct >= 0 && (!k->set || memcmp(pm, k->m, sizeof k->m))) return NULL;
        int ok = 1;
        for (int w = 0; w < 4 && ok; w++) ok = !(pm[w] & ~k->m[w]) && k->tb[w] == tb[w];
        if (!ok) continue;
        uint64_t mm[4] = { 0, 0, 0, 0 };
        for (uint32_t j = 0; j < k->n; j++) {
            const nvmtl_slot *sl = &t->s[which][k->slot[j]];
            if (sl->kind == k->kind[j] && sl->h == k->h[j] && sl->off == k->off[j]) mm[k->slot[j] >> 6] |= 1ull << (k->slot[j] & 63);
        }
        if (k->m[NVMTL_ADDRESS_BINDING >> 6] >> (NVMTL_ADDRESS_BINDING & 63) & 1) mm[NVMTL_ADDRESS_BINDING >> 6] |= 1ull << (NVMTL_ADDRESS_BINDING & 63);
        for (int w = 0; w < 4 && ok; w++) ok = !(pm[w] & ~mm[w]);
        if (!ok) continue;
        memcpy(match, mm, sizeof mm);
        return k;
    }
    return NULL;
}
static void nvmtl_setcache_note(nvmtl_bindtable *t, uint32_t which, VkDescriptorSet set, unsigned idx, const uint64_t *m,
                                const uint64_t *tb, uint32_t dyn, void *tab, int direct)
{
    uint32_t n = 0;
    for (int k = 0; k < 4; k++) n += (uint32_t)__builtin_popcountll(m[k]);
    if (n > NVMTL_SETKEY_SLOTS) return;
    uint32_t index = direct >= 0 ? (uint32_t)direct : t->nkey[which]++ % NVMTL_SETCACHE_N;
    struct nvmtl_setkey *k = &t->key[which][index];
    k->set = set; k->idx = idx; k->dyn = dyn; k->tab = tab; k->n = 0;
    memcpy(k->m, m, sizeof k->m); memcpy(k->tb, tb, sizeof k->tb);
    for (int w = 0; w < 4; w++)
        for (uint64_t b = m[w]; b; b &= b - 1) {
            const uint32_t i = (uint32_t)w * 64 + (uint32_t)__builtin_ctzll(b);
            if (i == NVMTL_ADDRESS_BINDING) continue;
            const nvmtl_slot *sl = &t->s[which][i];
            k->slot[k->n] = (uint16_t)i; k->kind[k->n] = sl->kind; k->h[k->n] = sl->h; k->off[k->n] = sl->off; k->n++;
        }
}
