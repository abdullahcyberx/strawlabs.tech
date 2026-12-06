import { afterEach, describe, expect, it, vi } from 'vitest';
import { apiFetch, ApiClientError, setCsrfToken } from './api';
import { beginActivity, getActivity, subscribeActivity } from './requestActivity';
afterEach(() => { vi.unstubAllGlobals(); setCsrfToken(null); expect(getActivity()).toBe(0); });
describe('Request activity lifecycle', () => {
  it('counts overlapping requests and idempotent cleanup', () => {
    const history:number[]=[]; const off=subscribeActivity(()=>history.push(getActivity()));
    const a=beginActivity(), b=beginActivity(); a(); a(); b(); off();
    expect(history).toEqual([1,2,1,0]);
  });
  it('remains active until both responses have been decoded', async () => {
    const resolve:Array<(value:Response)=>void>=[];
    vi.stubGlobal('fetch',vi.fn(()=>new Promise<Response>(r=>resolve.push(r))));
    const a=apiFetch('/a'),b=apiFetch('/b'); expect(getActivity()).toBe(2);
    resolve[0]!(Response.json({a:1})); await expect(a).resolves.toEqual({a:1}); expect(getActivity()).toBe(1);
    resolve[1]!(Response.json({b:2})); await b; expect(getActivity()).toBe(0);
  });
  it('preserves authenticated request headers and credentials', async () => {
    setCsrfToken('test-token'); const mocked=vi.fn(async (_path:string, _init:RequestInit)=>Response.json({ok:true}));vi.stubGlobal('fetch',mocked);
    await apiFetch('/write',{method:'POST',body:'{}'});
    const init=mocked.mock.calls[0]![1];expect(init.credentials).toBe('include');expect(new Headers(init.headers).get('X-CSRF-Token')).toBe('test-token');
  });
  it('clears after a rejected HTTP response without changing errors', async () => {
    vi.stubGlobal('fetch',vi.fn(async()=>Response.json({error:{code:'DENIED',message:'Denied'}},{status:403})));
    await expect(apiFetch('/denied')).rejects.toMatchObject({status:403,code:'DENIED',message:'Denied'});expect(getActivity()).toBe(0);
  });
  it('clears after network or abort failures', async () => {
    vi.stubGlobal('fetch',vi.fn(async()=>{throw new DOMException('Aborted','AbortError');}));
    await expect(apiFetch('/cancel')).rejects.toMatchObject({name:'AbortError'});expect(getActivity()).toBe(0);
  });
  it('clears after invalid JSON', async () => {
    vi.stubGlobal('fetch',vi.fn(async()=>new Response('not json')));
    await expect(apiFetch('/bad')).rejects.toBeInstanceOf(SyntaxError);expect(getActivity()).toBe(0);
  });
  it('keeps existing non-JSON error fallback',async()=>{
    vi.stubGlobal('fetch',vi.fn(async()=>new Response('error',{status:503})));
    await expect(apiFetch('/failed')).rejects.toBeInstanceOf(ApiClientError);expect(getActivity()).toBe(0);
  });
});
