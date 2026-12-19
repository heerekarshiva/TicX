import 'server-only';
import { put, del } from '@vercel/blob';

// Object storage on Vercel Blob. Same call shape the app used for buckets:
// storage.from(bucket).upload(path, body, opts) / getPublicUrl(path) / remove(paths).
// 'ticket-uploads' holds ticket files and is private; every other bucket is public.
const PRIVATE_BUCKETS = new Set(['ticket-uploads']);

function storeId(): string {
  const token = process.env.BLOB_READ_WRITE_TOKEN ?? '';
  return (token.split('_')[3] ?? '').toLowerCase();
}

export function blobBaseUrl(): string {
  return process.env.NEXT_PUBLIC_BLOB_BASE_URL || (storeId() ? `https://${storeId()}.public.blob.vercel-storage.com` : '');
}

export function storageFrom(bucket: string) {
  const isPrivate = PRIVATE_BUCKETS.has(bucket);
  return {
    async upload(path: string, body: Buffer | Blob | ArrayBuffer, opts?: { contentType?: string; upsert?: boolean; cacheControl?: string }) {
      try {
        if (!process.env.BLOB_READ_WRITE_TOKEN) throw new Error('BLOB_READ_WRITE_TOKEN is not set');
        const buf = body instanceof ArrayBuffer ? Buffer.from(body) : body;
        const res = await put(`${bucket}/${path}`, buf as any, {
          access: isPrivate ? 'private' : 'public',
          contentType: opts?.contentType,
          addRandomSuffix: false,
          allowOverwrite: !!opts?.upsert,
          cacheControlMaxAge: opts?.cacheControl ? Number(opts.cacheControl.match(/max-age=(\d+)/)?.[1] ?? opts.cacheControl) || undefined : undefined
        } as any);
        return { data: { path, url: res.url }, error: null as null };
      } catch (e: any) {
        return { data: null, error: { message: e?.message ?? 'upload failed' } };
      }
    },
    getPublicUrl(path: string) {
      return { data: { publicUrl: `${blobBaseUrl()}/${bucket}/${path}` } };
    },
    async remove(paths: string[]) {
      try {
        await del(paths.map((p) => `${blobBaseUrl()}/${bucket}/${p}`));
        return { data: paths, error: null as null };
      } catch (e: any) {
        return { data: null, error: { message: e?.message ?? 'remove failed' } };
      }
    }
  };
}
