import assert from 'node:assert/strict';
import {
  encodeDismissLine,
  encodePopupLine,
  isCompletionEvent,
  isSessionBeingViewed,
  normalizeProjectPath,
  parseViewingRequest,
  projectKey,
  resolveTitle,
} from '../notify.js';

const main = { header: {} };
const completed = { type: 'turn/end', data: { reason: { kind: 'completed' } } };

assert.equal(isCompletionEvent(main, completed), true);
assert.equal(isCompletionEvent(main, { type: 'turn/end', data: { reason: { kind: 'aborted' } } }), false);
assert.equal(isCompletionEvent(main, { type: 'turn/end', data: { reason: { kind: 'error' } } }), false);
assert.equal(isCompletionEvent(main, { type: 'turn/start', data: { turn: 1 } }), false);
assert.equal(isCompletionEvent({ header: { origin: 'subagent' } }, completed), false);
assert.equal(isCompletionEvent({ header: { origin: 'side' } }, completed), false);

assert.equal(resolveTitle({ sessionTitle: { get: () => ({ title: '  测试   标题 ' }) } }, main), '测试 标题');
assert.equal(resolveTitle({ get: () => ({ get: () => ({ title: '服务标题' }) }) }, main), '服务标题');
assert.equal(resolveTitle({ sessionTitle: { get: () => undefined } }, main), '对话已完成');
assert.equal(resolveTitle({ sessionTitle: { get: () => { throw new Error('x'); } } }, main), '对话已完成');

const line = encodePopupLine('测试 "引号" 标题\n第二行');
assert.equal(line.endsWith('\n'), true);
assert.equal(line.indexOf('\n'), line.length - 1);
assert.deepEqual(JSON.parse(line), { title: '测试 "引号" 标题\n第二行' });

const withId = encodePopupLine({ title: '会话标题', id: 'sess-123' });
assert.deepEqual(JSON.parse(withId), { title: '会话标题', id: 'sess-123' });
const noId = encodePopupLine({ title: '无会话' });
assert.deepEqual(JSON.parse(noId), { title: '无会话' });
const withProject = encodePopupLine({ title: '项目提醒', id: 'sess-1', project: 'c:/work/demo' });
assert.deepEqual(JSON.parse(withProject), { title: '项目提醒', id: 'sess-1', project: 'c:/work/demo' });

assert.equal(normalizeProjectPath('  C:\\Work\\Demo\\  '), 'c:/work/demo');
assert.equal(projectKey({ id: 'a', header: { cwd: 'C:\\Work\\Demo\\' } }), 'c:/work/demo');
assert.equal(projectKey({ id: 'b', header: { cwd: 'c:/work/demo' } }), 'c:/work/demo');
assert.equal(projectKey({ id: 'only-id', header: {} }), 'session:only-id');
assert.equal(projectKey({ header: {} }), '');

const dismissLine = encodeDismissLine('sess-123');
assert.deepEqual(JSON.parse(dismissLine), { action: 'dismiss', sessionId: 'sess-123' });
assert.equal(encodeDismissLine('   '), '');

assert.equal(isSessionBeingViewed('sess-1', { id: 'sess-1' }), true);
assert.equal(isSessionBeingViewed('sess-1', { id: 'sess-2' }), false);
assert.equal(isSessionBeingViewed('', { id: 'sess-1' }), false);

assert.deepEqual(parseViewingRequest('{"sessionId":"sess-1"}'), { sessionId: 'sess-1' });
assert.deepEqual(parseViewingRequest('{"sessionId":"  "}'), { sessionId: '' });
assert.equal(parseViewingRequest('{"sessionId":123}'), null);
assert.equal(parseViewingRequest('not json'), null);
assert.equal(parseViewingRequest(JSON.stringify({ sessionId: 'x'.repeat(513) })), null);

console.log('notify logic ok');
