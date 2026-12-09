import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import test from 'node:test';

import { observeLoginFlow } from './observe_login_flow.mjs';

function restricted(fields) {
  return new Proxy(fields, {
    get(object, key) {
      if (key === 'then') return undefined;
      assert.ok(Object.hasOwn(object, key), `Unexpected access to ${String(key)}`);
      return object[key];
    },
  });
}

function request(url, { page, resource = 'document', method = 'GET', previous = null } = {}) {
  return restricted({
    url: () => url,
    resourceType: () => resource,
    isNavigationRequest: () => resource === 'document',
    redirectedFrom: () => previous,
    method: () => method,
    frame: () => {
      const currentPage = page();
      if (!currentPage) throw new Error('private frame diagnostics');
      return { page: () => currentPage };
    },
  });
}

function respond(context, source, status) {
  context.emit('response', restricted({ request: () => source, status: () => status }));
}

test('observes status, redirect, popup and async request without accessing sensitive fields', async () => {
  const context = new EventEmitter();
  const initialPage = restricted({});
  const popup = restricted({ opener: async () => initialPage });
  const events = [];
  observeLoginFlow(context, initialPage, (event) => events.push(event));

  const login = request('https://id.tsinghua.edu.cn/do/off/ui/auth/login/form/privateLoginId/0?x=privateState#privateFragment', {
    page: () => initialPage,
  });
  context.emit('request', login);
  respond(context, login, 302);

  let popupReady = false;
  const roam = request('https://learn.tsinghua.edu.cn/b/j_spring_security_thauth_roaming_entry?ticket=privateTicket', {
    page: () => popupReady ? popup : null,
    previous: login,
  });
  context.emit('request', roam);
  popupReady = true;
  context.emit('page', popup);
  await Promise.resolve();
  respond(context, roam, 200);

  const check = request('https://id.tsinghua.edu.cn/do/off/ui/auth/login/checkSingle', {
    page: () => popup,
    resource: 'fetch',
    method: 'POST',
  });
  context.emit('request', check);
  context.emit('requestfailed', check);

  assert.deepEqual(events, [
    { event: 'window', page: 1, kind: 'initial', opener: null },
    { event: 'request', id: 1, page: 1, redirectedFrom: null, kind: 'navigation', endpoint: 'identity.login-form', method: 'GET' },
    { event: 'response', id: 1, page: 1, status: 302 },
    {
      event: 'request', id: 2, page: null, redirectedFrom: 1, kind: 'navigation', endpoint: 'learn.roaming',
      pathTemplate: '/b/j_spring_security_thauth_roaming_entry', hasTicketParameter: true, hasPathParameter: false, method: 'GET',
    },
    { event: 'window', page: 2, kind: 'popup', opener: 1 },
    { event: 'response', id: 2, page: 2, status: 200 },
    { event: 'request', id: 3, page: 2, redirectedFrom: null, kind: 'async', endpoint: 'identity.check-single', method: 'POST' },
    { event: 'transport-failure', id: 3, page: 2 },
  ]);
});

test('classifies unknown paths and hosts without echoing input and skips ordinary resources', () => {
  const context = new EventEmitter();
  const initialPage = restricted({});
  const events = [];
  observeLoginFlow(context, initialPage, (event) => events.push(event));

  const page = () => initialPage;
  const unknown = request('https://privateUser:privatePassword@id.tsinghua.edu.cn/privatePath;privateSession?secret=privateQuery#privateFragment', {
    page,
    resource: 'xhr',
    method: 'privateMethod',
  });
  const lookalike = request('https://id.tsinghua.edu.cn.privateDomain/do/off/ui/auth/login/check', { page });
  const unrelated = request('https://privateDomain/privatePath', { page, resource: 'fetch' });
  const asset = request('https://id.tsinghua.edu.cn/privateFile.png', { page, resource: 'image' });
  for (const entry of [unknown, lookalike, unrelated, asset]) {
    context.emit('request', entry);
    respond(context, entry, 200);
  }

  assert.deepEqual(events.slice(1), [
    { event: 'request', id: 1, page: 1, redirectedFrom: null, kind: 'async', endpoint: 'identity.other', method: 'OTHER' },
    { event: 'response', id: 1, page: 1, status: 200 },
    { event: 'request', id: 2, page: 1, redirectedFrom: null, kind: 'navigation', endpoint: 'external', method: 'GET' },
    { event: 'response', id: 2, page: 1, status: 200 },
  ]);
  assert.doesNotMatch(JSON.stringify(events), /private|tsinghua\.edu\.cn/);
});

test('keeps known file downloads and calendar JSONP without exposing their identifiers', () => {
  const context = new EventEmitter();
  const initialPage = restricted({});
  const events = [];
  observeLoginFlow(context, initialPage, (event) => events.push(event));

  const page = () => initialPage;
  const routes = [
    ['https://learn.tsinghua.edu.cn/f/redirectByStuOrTeacher', 'document'],
    ['https://learn.tsinghua.edu.cn/b/wlxt/kczy/zy/student/detail?id=privateHomework', 'xhr'],
    ['https://learn.tsinghua.edu.cn/b/wlxt/kczy/zy/student/downloadFile/privateCourse/privateAttachment', 'other'],
    ['https://webvpn.tsinghua.edu.cn/https/privateGatewayRoute/jxmh_out.do?jsoncallback=privateCallback', 'script'],
    ['https://webvpn.tsinghua.edu.cn/https/privateGatewayRoute/privateScript.js', 'script'],
  ];
  for (const [url, resource] of routes) {
    const entry = request(url, { page, resource });
    context.emit('request', entry);
    respond(context, entry, 200);
  }

  assert.deepEqual(events.filter((event) => event.event === 'request').map((event) => event.endpoint), [
    'learn.role-redirect', 'learn.homework-detail', 'learn.homework-download', 'webvpn.registrar.calendar',
  ]);
  assert.doesNotMatch(JSON.stringify(events), /private|tsinghua\.edu\.cn/);
});

test('reports only allowlisted templates and parameter presence for Learn navigations', () => {
  const context = new EventEmitter();
  const initialPage = restricted({});
  const events = [];
  observeLoginFlow(context, initialPage, (event) => events.push(event));
  const page = () => initialPage;

  const fixtures = [
    [
      '/f;privateParams/j_spring_security_thauth_roaming_entry;jsessionid=privateSession?ticket=privateTicket',
      ['learn.roaming', '/f/j_spring_security_thauth_roaming_entry', true, true],
    ],
    [
      '/j_spring_security_thauth_roaming_entry?privateKey=privateValue',
      ['learn.roaming', '/j_spring_security_thauth_roaming_entry', false, false],
    ],
    [
      '/b/j_spring_security_sso_thauth_roaming_v2_privateSuffix?%74icket=privateTicket',
      ['learn.other', '/b/j_spring_security_sso_thauth_roaming_v2_:word', true, false],
    ],
    [
      '/b/privatePath/callback;privateParams/privateId/privateTail?privateKey=ticket%3DprivateTicket',
      ['learn.other', '/b/:segment/callback/:segment/:rest', false, true],
    ],
  ];
  for (const [path] of fixtures) {
    context.emit('request', request(`https://learn.tsinghua.edu.cn${path}`, { page }));
  }
  context.emit('request', request('https://learn.tsinghua.edu.cn/b/privatePath?ticket=privateTicket', { page, resource: 'xhr' }));
  context.emit('request', request('http://learn.tsinghua.edu.cn/b/privatePath?ticket=privateTicket', { page }));

  const observed = events.slice(1).map((event) => [
    event.endpoint, event.pathTemplate, event.hasTicketParameter, event.hasPathParameter,
  ]);
  assert.deepEqual(observed, [
    ...fixtures.map(([, expected]) => expected),
    ['learn.other', undefined, undefined, undefined],
    ['external', undefined, undefined, undefined],
  ]);
  assert.doesNotMatch(JSON.stringify(events), /private|jsessionid|tsinghua\.edu\.cn/);
});
