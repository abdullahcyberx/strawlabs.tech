import fs from 'node:fs';
import { Readable } from 'node:stream';

export interface StorageConfig { url: string; key: string; bucket: string }

// Private Storage only. Never disclose credentials, public URLs or signed URLs.
export class SupabaseAttachmentStorage {
  constructor(private readonly config: StorageConfig) {
    if (!/^https:\/\/[a-z0-9-]+\.supabase\.co\/?$/.test(config.url)) throw new Error('Invalid storage URL');
    if (!/^[a-z0-9][a-z0-9-]{0,62}$/.test(config.bucket)) throw new Error('Invalid storage bucket');
  }
  private endpoint(key?: string, authenticated = false) {
    if (key !== undefined && !/^[0-9a-f-]{36}\.dat$/i.test(key)) throw new Error('Invalid storage key');
    return `${this.config.url.replace(/\/$/, '')}/storage/v1/object/${authenticated ? 'authenticated/' : ''}${this.config.bucket}${key ? '/' + key : ''}`;
  }
  private headers(extra: Record<string,string> = {}) {
    return { apikey: this.config.key, ...(this.config.key.startsWith('sb_secret_') ? {} : { Authorization: `Bearer ${this.config.key}` }), ...extra };
  }
  async put(key: string, filename: string) {
    // Pilot max is 6 MiB; standard upload is adequate at this size.
    const body = await fs.promises.readFile(filename);
    const res = await fetch(this.endpoint(key), { method: 'POST', headers: this.headers({ 'Content-Type': 'application/octet-stream', 'x-upsert': 'false' }), body: new Uint8Array(body), redirect: 'error', signal: AbortSignal.timeout(60_000) });
    await res.body?.cancel();
    if (!res.ok) throw new Error(`Private storage upload failed (${res.status})`);
  }
  async get(key: string): Promise<Readable> {
    const res = await fetch(this.endpoint(key, true), { headers: this.headers(), redirect: 'error', signal: AbortSignal.timeout(60_000) });
    if (!res.ok || !res.body) {
      await res.body?.cancel();
      throw new Error(`Private storage download failed (${res.status})`);
    }
    return Readable.fromWeb(res.body as unknown as Parameters<typeof Readable.fromWeb>[0]);
  }
  async remove(key: string) {
    // Supabase's batch removal endpoint takes a prefixes JSON array.
    this.endpoint(key); // validate before deletion
    const res = await fetch(this.endpoint(), { method: 'DELETE', headers: this.headers({ 'Content-Type': 'application/json' }), body: JSON.stringify({ prefixes: [key] }), redirect: 'error', signal: AbortSignal.timeout(30_000) });
    await res.body?.cancel();
    if (!res.ok) throw new Error(`Private storage deletion failed (${res.status})`);
  }
}
