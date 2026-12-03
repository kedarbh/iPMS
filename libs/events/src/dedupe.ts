export interface DedupeStore {
  seen(eventId: string): Promise<boolean>;
  remember(eventId: string): Promise<void>;
  /**
   * Forgets every event this store has seen.
   *
   * A replay (deleting a durable so JetStream redelivers from the start) must
   * call this first. Otherwise a store that outlives the process drops every
   * replayed event as a duplicate, and the rebuild reports success while
   * changing nothing. Only the caller knows a replay was asked for, so the
   * store cannot decide this on its own.
   */
  clear(): Promise<void>;
}

/** Bounded LRU. Used in tests and single-process services. */
export class InMemoryDedupeStore implements DedupeStore {
  private readonly entries = new Set<string>();

  constructor(private readonly maxEntries = 10_000) {}

  async seen(eventId: string): Promise<boolean> {
    return this.entries.has(eventId);
  }

  async remember(eventId: string): Promise<void> {
    this.entries.add(eventId);
    while (this.entries.size > this.maxEntries) {
      const oldest = this.entries.values().next().value as string | undefined;
      if (oldest === undefined) break;
      this.entries.delete(oldest);
    }
  }

  async clear(): Promise<void> {
    this.entries.clear();
  }
}

export interface RedisLike {
  set(key: string, value: string, mode: 'EX', ttl: number, flag: 'NX'): Promise<string | null>;
  exists(key: string): Promise<number>;
  scan(cursor: string, match: 'MATCH', pattern: string, count: 'COUNT', n: number): Promise<[string, string[]]>;
  unlink(...keys: string[]): Promise<number>;
}

/** Survives restarts and works across replicas. TTL must exceed the stream's redelivery window. */
export class RedisDedupeStore implements DedupeStore {
  constructor(
    private readonly redis: RedisLike,
    private readonly prefix: string,
    private readonly ttlSeconds = 24 * 60 * 60,
  ) {}

  private key(eventId: string): string {
    return `dedupe:${this.prefix}:${eventId}`;
  }

  async seen(eventId: string): Promise<boolean> {
    return (await this.redis.exists(this.key(eventId))) === 1;
  }

  async remember(eventId: string): Promise<void> {
    await this.redis.set(this.key(eventId), '1', 'EX', this.ttlSeconds, 'NX');
  }

  /**
   * Deletes every key in this store's namespace and no other.
   *
   * A cursor scan rather than `KEYS` so Redis is never blocked for the length
   * of the keyspace, and `unlink` so a large namespace is reclaimed off Redis's
   * main thread.
   */
  async clear(): Promise<void> {
    let cursor = '0';
    do {
      const [next, keys] = await this.redis.scan(cursor, 'MATCH', `dedupe:${this.prefix}:*`, 'COUNT', 500);
      cursor = next;
      if (keys.length > 0) await this.redis.unlink(...keys);
    } while (cursor !== '0');
  }
}
