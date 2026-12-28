import assert from 'node:assert/strict';
import { test } from 'node:test';
import { classifyHttp, readable } from '../src/errors.ts';
import type { ErrorKind, Provider } from '../src/protocol.ts';

// The providers' own words, from their documentation and their public error lists.
const CASES: [Provider, number, string, ErrorKind][] = [
  // No money left.
  ['anthropic', 400, '{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing to upgrade or purchase credits."}}', 'quota'],
  ['anthropic', 400, '{"type":"error","error":{"type":"invalid_request_error","message":"You have reached your specified API usage limits. You will regain access on 2027-01-01 at 00:00 UTC."}}', 'quota'],
  ['anthropic', 402, '{"type":"error","error":{"type":"billing_error","message":"…"}}', 'quota'],
  ['openai', 429, '{"error":{"message":"You exceeded your current quota, please check your plan and billing details.","type":"insufficient_quota","code":"insufficient_quota"}}', 'quota'],
  ['openai', 400, '{"error":{"message":"Billing hard limit has been reached","type":"invalid_request_error","code":"billing_hard_limit_reached"}}', 'quota'],
  ['google', 429, '{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and billing details.","status":"RESOURCE_EXHAUSTED","details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}', 'quota'],
  ['google', 429, '{"error":{"code":429,"message":"Your prepayment credits are depleted.","status":"RESOURCE_EXHAUSTED"}}', 'quota'],
  ['openrouter', 402, '{"error":{"code":402,"message":"This request requires more credits, or fewer max_tokens."}}', 'quota'],
  ['gateway', 402, '{"error":{"message":"Insufficient funds. Please add credits to your account.","type":"insufficient_funds"}}', 'quota'],
  // Too fast.
  ['anthropic', 429, '{"type":"error","error":{"type":"rate_limit_error","message":"This request would exceed your organization’s rate limit of 50,000 input tokens per minute."}}', 'rate_limited'],
  ['openai', 429, '{"error":{"message":"Rate limit reached for gpt-6-sol on tokens per min (TPM): Limit 30000.","code":"rate_limit_exceeded"}}', 'rate_limited'],
  ['google', 429, '{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and billing details.","status":"RESOURCE_EXHAUSTED","details":[{"violations":[{"quotaId":"GenerateRequestsPerMinutePerProjectPerModel"}]}]}}', 'rate_limited'],
  ['mistral', 429, '{"message":"Requests rate limit exceeded"}', 'rate_limited'],
  // The key.
  ['anthropic', 401, '{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}', 'auth'],
  ['anthropic', 403, '{"type":"error","error":{"type":"permission_error","message":"Your API key does not have permission to use the specified resource."}}', 'auth'],
  ['openai', 401, '{"error":{"message":"Incorrect API key provided: sk-ab***yz.","code":"invalid_api_key"}}', 'auth'],
  ['google', 400, '{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}', 'auth'],
  ['mistral', 401, '{"detail":"Unauthorized"}', 'auth'],
  ['ollama', 401, '', 'auth'],
  // The model.
  ['anthropic', 404, '{"type":"error","error":{"type":"not_found_error","message":"model: claude-nope"}}', 'model'],
  ['openai', 400, '{"error":{"message":"The requested model \'gpt-nope\' does not exist.","code":"model_not_found"}}', 'model'],
  ['mistral', 400, '{"object":"error","message":"Invalid model: mistral-nope","type":"invalid_model","code":"1500"}', 'model'],
  ['openrouter', 400, '{"error":{"message":"foo/bar is not a valid model ID","code":400}}', 'model'],
  ['openrouter', 404, '{"error":{"message":"No endpoints found for foo/bar.","code":404}}', 'model'],
  ['ollama', 404, '{"error":"model \\"gemma9\\" not found, try pulling it first"}', 'model'],
  // Too much text.
  ['anthropic', 400, '{"type":"error","error":{"type":"invalid_request_error","message":"prompt is too long: 1000230 tokens > 1000000 maximum"}}', 'too_long'],
  ['anthropic', 413, '{"type":"error","error":{"type":"request_too_large","message":"Request exceeds the maximum size"}}', 'too_long'],
  ['openai', 400, '{"error":{"message":"Your input exceeds the context window of this model.","code":"context_length_exceeded"}}', 'too_long'],
  ['google', 400, '{"error":{"code":400,"message":"The input token count (1200000) exceeds the maximum number of tokens allowed (1048576).","status":"INVALID_ARGUMENT"}}', 'too_long'],
  // Down.
  ['anthropic', 529, '{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}', 'overloaded'],
  ['openai', 503, '{"error":{"message":"The server is currently overloaded with other requests."}}', 'overloaded'],
  ['google', 503, '{"error":{"code":503,"message":"The model is overloaded. Please try again later.","status":"UNAVAILABLE"}}', 'overloaded'],
  ['openrouter', 502, '{"error":{"code":502,"message":"Provider returned error"}}', 'overloaded'],
  // Refused.
  ['openrouter', 403, '{"error":{"code":403,"message":"Your chosen model requires moderation and your input was flagged"}}', 'refused'],
  // Anything else about the request, tools included: worth a simpler try.
  ['ollama', 400, '{"error":"registry.ollama.ai/library/gemma does not support tools"}', 'rejected'],
  ['openrouter', 404, '{"error":{"message":"No endpoints found that support tool use.","code":404}}', 'rejected'],
  ['openai', 400, '{"error":{"message":"Invalid schema for response_format","type":"invalid_request_error"}}', 'rejected'],
  ['google', 400, '{"error":{"code":400,"message":"Tool use with function calling is unsupported","status":"INVALID_ARGUMENT"}}', 'rejected'],
];

for (const [provider, status, body, kind] of CASES) {
  test(`${provider} ${status} ${body.slice(0, 90)} → ${kind}`, () => assert.equal(classifyHttp(provider, status, body), kind));
}

test('what the administrator reads: the provider’s sentence, never the key', () => {
  const key = 'sk-ant-api03-AbCdEf123456';
  assert.equal(readable('{"error":{"message":"Your credit balance is too low"}}\nBad Request', key), 'Your credit balance is too low');
  assert.equal(readable(`Invalid key ${key}!`, key), 'Invalid key …!');
  assert.equal(readable('{"error":{"message":"Incorrect API key provided: sk-ab***************yz. Find yours."}}', key), 'Incorrect API key provided: … Find yours.');
  assert.ok(readable('x'.repeat(1000), undefined).length <= 301);
});

test('an emoji cut in two stays readable JSON for the server', () => {
  const cut = readable(`${'x'.repeat(299)}😀 et la suite`, undefined);
  assert.ok(cut.isWellFormed(), cut);
});
