import { describe, expect, it, vi } from 'vitest';
import { DurableConsumer } from './consumer.js';
import { InMemoryDedupeStore, RedisDedupeStore, type RedisLike } from './dedupe.js';
import type { EventBus } from './bus.service.js';

/** A broker that remembers durables the way JetStream does: one filter each. */
function fakeBus(existing: Record<string, { filter_subject?: string; filter_subjects?: string[] }> = {}) {
  const durables = new Map(Object.entries(existing));
  const manager = {
    streams: { find: vi.fn(async () => 'IAM') },
    consumers: {
      add: vi.fn(async (_stream: string, cfg: { durable_name: string; filter_subject: string }) => {
        if (durables.has(cfg.durable_name)) throw new Error('consumer already exists');
        durables.set(cfg.durable_name, { filter_subject: cfg.filter_subject });
      }),
      info: vi.fn(async (_stream: string, durable: string) => ({ config: durables.get(durable)! })),
    },
  };
  const jetstream = {
    consumers: {
      get: vi.fn(async () => ({
        consume: async () => (async function* () { /* no messages */ })(),
      })),
    },
  };
  return { manager: () => manager, jetstream: () => jetstream } as unknown as EventBus;
}

const noop = async (): Promise<void> => {};

describe('DurableConsumer.subscribe', () => {
  it('refuses a second subject on a durable it already registered', async () => {
    const consumer = new DurableConsumer(fakeBus(), new InMemoryDedupeStore());
    await consumer.subscribe('iam.scope.granted', 'scope-cache', noop);
    await expect(consumer.subscribe('iam.scope.revoked', 'scope-cache', noop))
      .rejects.toThrow(/already subscribed to "iam.scope.granted"/);
  });

  it('refuses a durable that exists on the broker with a different filter', async () => {
    const bus = fakeBus({ 'scope-cache': { filter_subject: 'iam.scope.granted' } });
    const consumer = new DurableConsumer(bus, new InMemoryDedupeStore());
    await expect(consumer.subscribe('iam.scope.revoked', 'scope-cache', noop))
      .rejects.toThrow(/filtering \["iam.scope.granted"\], not "iam.scope.revoked"/);
  });

  it('refuses a durable on the broker that filters several subjects', async () => {
    const bus = fakeBus({ 'scope-cache': { filter_subjects: ['iam.scope.granted', 'iam.scope.revoked'] } });
    const consumer = new DurableConsumer(bus, new InMemoryDedupeStore());
    await expect(consumer.subscribe('iam.scope.granted', 'scope-cache', noop)).rejects.toThrow(/already exists/);
  });

  it('reuses an existing durable with the same filter, as on every restart', async () => {
    const bus = fakeBus({ 'scope-granted': { filter_subject: 'iam.scope.granted' } });
    const consumer = new DurableConsumer(bus, new InMemoryDedupeStore());
    await expect(consumer.subscribe('iam.scope.granted', 'scope-granted', noop)).resolves.toBeUndefined();
  });

  it('accepts one durable per subject', async () => {
    const consumer = new DurableConsumer(fakeBus(), new InMemoryDedupeStore());
    await consumer.subscribe('iam.scope.granted', 'scope-granted', noop);
    await expect(consumer.subscribe('iam.scope.revoked', 'scope-revoked', noop)).resolves.toBeUndefined();
  });
});

describe('replay through a cleared dedupe store', () => {
  it('delivers an event again after clear(), and not before', async () => {
    const dedupe = new InMemoryDedupeStore();
    const consumer = new DurableConsumer(fakeBus(), dedupe);
    const handled: string[] = [];
    await consumer.subscribe<unknown>('iam.scope.granted', 'scope-granted', async (e) => { handled.push(e.eventId); });
    const envelope = { eventId: 'e1', subject: 'iam.scope.granted', correlationId: 'c1', payload: {} } as never;

    await consumer.handleEnvelope(envelope);
    await consumer.handleEnvelope(envelope);
    expect(handled).toEqual(['e1']);

    await dedupe.clear();
    await consumer.handleEnvelope(envelope);
    expect(handled).toEqual(['e1', 'e1']);
  });
});

describe('RedisDedupeStore.clear', () => {
  it('unlinks only its own namespace, across scan pages', async () => {
    const keys = new Set(['dedupe:project-scope:a', 'dedupe:project-scope:b', 'dedupe:audit:a']);
    const pages: Record<string, [string, string[]]> = {
      '0': ['7', ['dedupe:project-scope:a']],
      '7': ['0', ['dedupe:project-scope:b']],
    };
    const redis = {
      scan: vi.fn(async (cursor: string, _m: 'MATCH', pattern: string) => {
        expect(pattern).toBe('dedupe:project-scope:*');
        return pages[cursor]!;
      }),
      unlink: vi.fn(async (...ks: string[]) => { ks.forEach((k) => keys.delete(k)); return ks.length; }),
    } as unknown as RedisLike;

    await new RedisDedupeStore(redis, 'project-scope').clear();
    expect([...keys]).toEqual(['dedupe:audit:a']);
  });
});
