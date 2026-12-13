import { describe, expect, it } from 'vitest';
import { parseBulk } from './BulkSoloImport';
const sample = {title:'Sample challenge',description:'A synthetic test',category:'Misc',flagValue:'STRAW{example}'};
const parse = (rows:unknown, existing:string[] = []) => parseBulk(JSON.stringify(rows),existing);
describe('Bulk private import',()=>{
 it('normalizes fields and defaults to private',()=>{expect(parse([sample])[0]).toMatchObject({visibility:'PRIVATE',scoring:'STATIC',initialPoints:100,minPoints:100});});
 it('rejects duplicate titles, including existing titles',()=>{expect(()=>parse([sample,{...sample,title:'SAMPLE CHALLENGE'}])).toThrow(/duplicate/);expect(()=>parse([sample],['Sample challenge'])).toThrow(/duplicate/);});
 it('rejects forged ID, digest, or visibility',()=>{for(const k of ['id','digest','visibility'])expect(()=>parse([{...sample,[k]:'bad'}])).toThrow(/unknown/);});
 it('rejects invalid points, flags and too many rows',()=>{expect(()=>parse([{...sample,initialPoints:0}])).toThrow();expect(()=>parse([{...sample,flagValue:'REPLACE_WITH_REAL_FLAG'}])).toThrow();expect(()=>parse(Array.from({length:21},(_,i)=>({...sample,title:'Sample '+i})))).toThrow();});
});

it('accepts versioned event template only after real flags are provided',()=>{
 const template={type:'strawlabs-event-template',version:1,event:{title:'Fixture'},challenges:[sample]};
 expect(parse(template)[0]?.title).toBe(sample.title);
 expect(()=>parse({...template,challenges:[{...sample,flagValue:'REPLACE_WITH_REAL_FLAG'}]})).toThrow();
});
