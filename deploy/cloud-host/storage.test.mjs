import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { SupabaseAttachmentStorage } from '../../apps/api/src/modules/attachments/supabaseStorage.ts';
const config={url:'https://example.supabase.co',key:'test-server-only-key',bucket:'strawlabs-attachments'};
const key='a1234567-b123-4123-8123-a123456789ab.dat';
test('private upload/download/delete use server credentials and reject redirects',async t=>{
 const dir=await mkdtemp(join(tmpdir(),'straw-test-'));
 const file=join(dir,'test.dat'); await writeFile(file,'content');
 const calls=[];
 t.mock.method(globalThis,'fetch',async(url,init)=>{ calls.push({url,init});return new Response(init.method==='GET'||!init.method?'content':'{}'); });
 try {
  const store=new SupabaseAttachmentStorage(config);
  await store.put(key,file);
  const stream=await store.get(key); const chunks=[];for await(const chunk of stream)chunks.push(chunk);assert.equal(Buffer.concat(chunks).toString(),'content');
  await store.remove(key);
  assert.equal(calls.length,3);
  assert.equal(calls[0].url,`${config.url}/storage/v1/object/${config.bucket}/${key}`);
  assert.equal(calls[0].init.headers['x-upsert'],'false');
  assert.equal(calls[1].url,`${config.url}/storage/v1/object/authenticated/${config.bucket}/${key}`);
  assert.equal(calls[2].init.method,'DELETE'); assert.deepEqual(JSON.parse(calls[2].init.body),{prefixes:[key]});
  for(const {init} of calls){assert.equal(init.headers.Authorization,`Bearer ${config.key}`);assert.equal(init.redirect,'error');}
  await assert.rejects(store.get('../secret')); assert.equal(calls.length,3);
 } finally {await rm(dir,{recursive:true,force:true});}
});
test('storage fails closed on upstream denial',async t=>{
 t.mock.method(globalThis,'fetch',async()=>new Response('private details',{status:403}));
 const store=new SupabaseAttachmentStorage(config);
 await assert.rejects(store.get(key),/403/);
 await assert.rejects(store.remove(key),/403/);
 assert.throws(()=>new SupabaseAttachmentStorage({...config,url:'https://evil.example'}));
});
test('new Supabase secret keys use apikey without an invalid bearer JWT',async t=>{
 t.mock.method(globalThis,'fetch',async(url,init)=>{assert.equal(init.headers.apikey,'sb_secret_test');assert.equal(init.headers.Authorization,undefined);return new Response('ok');});
 const store=new SupabaseAttachmentStorage({...config,key:'sb_secret_test'});const stream=await store.get(key);for await(const chunk of stream) { assert.ok(chunk.length); }
});
