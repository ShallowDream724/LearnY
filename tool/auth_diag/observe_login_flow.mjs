import process from 'node:process';
import { pathToFileURL } from 'node:url';

const learnEntry = 'https://learn.tsinghua.edu.cn/';
const methods = new Set(['GET', 'POST', 'HEAD', 'OPTIONS', 'PUT', 'PATCH', 'DELETE']);
const learnOrigin = 'https://learn.tsinghua.edu.cn';
const roamingPaths = new Set([
  '/j_spring_security_thauth_roaming_entry',
  '/b/j_spring_security_thauth_roaming_entry',
  '/f/j_spring_security_thauth_roaming_entry',
]);
const safePathSegments = new Set([
  '', 'b', 'f', 'api', 'auth', 'callback', 'cas', 'check', 'continue', 'entry', 'login', 'oauth',
  'redirect', 'redirectByStuOrTeacher', 'roaming', 'sso', 'success', 'thauth', 'ticket', 'wlxt',
  'index', 'course', 'student', 'teacher',
]);
const springRoamingWords = new Set(['thauth', 'roaming', 'entry', 'auth', 'sso', 'check', 'login', 'callback', 'v2', 'v3', 'new']);
const learnEndpoints = new Map([
  ['/', 'learn.entry'],
  ['/f/login', 'learn.login'],
  ['/f/redirectByStuOrTeacher', 'learn.role-redirect'],
  ['/f/wlxt/index/course/student/', 'learn.course-home'],
  ['/b/wlxt/kc/v_wlkc_xs_xktjb_coassb/queryxnxq', 'learn.semester-list'],
  ['/b/kc/zhjw_v_code_xnxq/getCurrentAndNextSemester', 'learn.current-semester'],
  ['/b/wlxt/kczy/zy/student/zyListWj', 'learn.homework-todo'],
  ['/b/wlxt/kczy/zy/student/zyListYjwg', 'learn.homework-submitted'],
  ['/b/wlxt/kczy/zy/student/zyListYpg', 'learn.homework-graded'],
  ['/b/wlxt/kczy/zy/student/detail', 'learn.homework-detail'],
  ['/f/wlxt/kczy/zy/student/viewCj', 'learn.homework-feedback'],
  ['/b/wlxt/kj/wlkc_kjxxb/student/kjxxbByWlkcidAndSizeForStudent', 'learn.file-list'],
  ['/b/wlxt/kj/wlkc_kjxxb/student/downloadFile', 'learn.file-download'],
  ['/b/wlxt/common/auth/gnt', 'learn.registrar-ticket'],
]);

function learnPathTemplate(path) {
  const segments = path.split('/', 6).slice(1);
  const template = segments.slice(0, 4).map((segment) => {
    if (safePathSegments.has(segment)) return segment;
    const prefix = 'j_spring_security_';
    if (!segment.startsWith(prefix)) return ':segment';

    const words = segment.slice(prefix.length).split(/[_-]/, 7);
    if (!words.includes('thauth') && !words.includes('roaming')) return ':segment';
    const suffix = words.slice(0, 6).map((word) => springRoamingWords.has(word) ? word : ':word');
    if (words.length > 6) suffix.push(':rest');
    return ['j_spring_security', ...suffix].join('_');
  });
  if (segments.length > 4) template.push(':rest');
  return `/${template.join('/')}`;
}

function describeLearnNavigation(url, endpoint) {
  const path = url.pathname.replace(/;[^/]*/g, '');
  const hasPathParameter = /;[^/]+/.test(url.pathname);
  const hasTicketParameter = url.searchParams.has('ticket');
  const matchesRoaming = roamingPaths.has(path.replace(/\/$/, ''));
  if (endpoint !== 'learn.other' && !matchesRoaming && !hasPathParameter && !hasTicketParameter) return { endpoint };

  return {
    endpoint: matchesRoaming ? 'learn.roaming' : endpoint,
    pathTemplate: learnPathTemplate(path),
    hasTicketParameter,
    hasPathParameter,
  };
}

function classifyRegistrarPath(path) {
  switch (path) {
    case '/j_acegi_login.do': return 'registrar.login';
    case '/jxmh_out.do': return 'registrar.calendar';
    case '/sso_fail.jsp': return 'registrar.sso-failure';
    case '/timeout.jsp': return 'registrar.timeout';
    default: return null;
  }
}

function parseUrl(value) {
  try {
    return new URL(value);
  } catch {
    return null;
  }
}

function classifyEndpoint(url) {
  switch (url?.origin) {
    case learnOrigin:
      if (url.pathname.startsWith('/b/wlxt/kc/v_wlkc_xs_xkb_kcb_extend/student/loadCourseBySemesterId/')) return 'learn.course-list';
      if (url.pathname.startsWith('/b/wlxt/kczy/zy/student/downloadFile/')) return 'learn.homework-download';
      if (roamingPaths.has(url.pathname)) return 'learn.roaming';
      return learnEndpoints.get(url.pathname) ?? 'learn.other';
    case 'https://id.tsinghua.edu.cn':
      switch (url.pathname) {
        case '/do/off/ui/auth/login/check': return 'identity.check';
        case '/do/off/ui/auth/login/checkSingle': return 'identity.check-single';
        case '/b/doubleAuth/personal/saveFinger': return 'identity.trusted-device';
      }
      if (url.pathname.startsWith('/do/off/ui/auth/login/form/')) return 'identity.login-form';
      if (url.pathname.startsWith('/b/doubleAuth/')) return 'identity.double-auth';
      return 'identity.other';
    case 'https://oauth.tsinghua.edu.cn':
      return url.pathname === '/thu-oauth/callback' ? 'oauth.callback' : 'oauth.other';
    case 'https://zhjw.cic.tsinghua.edu.cn':
      return classifyRegistrarPath(url.pathname) ?? 'registrar.other';
    case 'https://webvpn.tsinghua.edu.cn': {
      if (url.pathname === '/') return 'webvpn.entry';
      if (url.pathname === '/login') return 'webvpn.login';
      const forwardedPath = /^\/https?\/[^/]+(\/.*)$/.exec(url.pathname)?.[1];
      const registrarEndpoint = classifyRegistrarPath(forwardedPath);
      return registrarEndpoint ? `webvpn.${registrarEndpoint}` : 'webvpn.other';
    }
    default:
      return 'external';
  }
}

export function observeLoginFlow(context, initialPage, write) {
  const requestIds = new WeakMap();
  const pageIds = new WeakMap([[initialPage, 1]]);
  let lastRequestId = 0;
  let lastPageId = 1;

  function idForPage(page) {
    if (!pageIds.has(page)) pageIds.set(page, ++lastPageId);
    return pageIds.get(page);
  }

  function pageForRequest(request) {
    try {
      return idForPage(request.frame().page());
    } catch {
      // A popup's first request can start before Playwright exposes its frame.
      return null;
    }
  }

  write({ event: 'window', page: 1, kind: 'initial', opener: null });
  context.on('page', (page) => {
    const id = idForPage(page);
    void page.opener().then((opener) => {
      write({ event: 'window', page: id, kind: opener ? 'popup' : 'tab', opener: opener ? idForPage(opener) : null });
    }).catch(() => {
      write({ event: 'window', page: id, kind: 'unknown', opener: null });
    });
  });

  context.on('request', (request) => {
    const resource = request.resourceType();
    const navigation = request.isNavigationRequest();
    const asyncRequest = resource === 'xhr' || resource === 'fetch';
    if (!navigation && !asyncRequest && resource !== 'script' && resource !== 'other') return;

    // The browser's URL is used only for classification and the presence of a ticket parameter.
    const url = parseUrl(request.url());
    const endpoint = classifyEndpoint(url);
    if (!navigation && !asyncRequest &&
        endpoint !== 'registrar.calendar' && endpoint !== 'webvpn.registrar.calendar' &&
        endpoint !== 'learn.file-download' && endpoint !== 'learn.homework-download') return;

    const previous = request.redirectedFrom();
    const redirectedFrom = previous ? requestIds.get(previous) ?? null : null;
    if (endpoint === 'external' && !navigation && redirectedFrom === null) return;

    const id = ++lastRequestId;
    requestIds.set(request, id);
    const method = request.method();
    const destination = navigation && url?.origin === learnOrigin
      ? describeLearnNavigation(url, endpoint)
      : { endpoint };
    write({
      event: 'request', id, page: pageForRequest(request), redirectedFrom,
      kind: navigation ? 'navigation' : 'async', ...destination,
      method: methods.has(method) ? method : 'OTHER',
    });
  });

  context.on('response', (response) => {
    const request = response.request();
    const id = requestIds.get(request);
    if (id === undefined) return;

    const status = response.status();
    if (Number.isInteger(status) && status >= 100 && status <= 599) {
      write({ event: 'response', id, page: pageForRequest(request), status });
    }
  });

  context.on('requestfailed', (request) => {
    const id = requestIds.get(request);
    if (id === undefined) return;
    write({ event: 'transport-failure', id, page: pageForRequest(request) });
  });
}

async function main() {
  // Playwright reads its debug settings during import and can log protocol payloads.
  for (const name of ['DEBUG', 'DEBUG_FILE', 'PWDEBUG', 'PWDEBUGIMPL', 'NODE_DEBUG', 'NODE_DEBUG_NATIVE', 'SSLKEYLOGFILE', 'CHROME_LOG_FILE']) {
    delete process.env[name];
  }

  let chromium;
  try {
    ({ chromium } = await import('playwright-core'));
  } catch {
    console.error('无法载入本项目的 playwright-core。');
    process.exitCode = 1;
    return;
  }

  const browser = await chromium.launch({
    channel: 'msedge',
    headless: false,
    handleSIGINT: false,
    args: ['--disable-logging'],
  });
  try {
    // The non-persistent Edge context has no saved credentials or existing cookies.
    const context = await browser.newContext({ acceptDownloads: false, viewport: null });
    const page = await context.newPage();
    observeLoginFlow(context, page, (event) => console.log(JSON.stringify(event)));

    console.error('请在新开的 Edge 窗口手动登录。完成后关闭该窗口，或在终端按 Ctrl+C。');
    await new Promise((resolve) => {
      function stop() {
        process.off('SIGINT', stop);
        browser.off('disconnected', stop);
        resolve();
      }
      function watchClose(tab) {
        tab.once('close', () => {
          setImmediate(() => {
            if (context.pages().length === 0) stop();
          });
        });
      }

      process.once('SIGINT', stop);
      browser.once('disconnected', stop);
      context.on('page', watchClose);
      watchClose(page);
      void page.goto(learnEntry, { waitUntil: 'domcontentloaded' }).catch(() => {
        if (!page.isClosed() && browser.isConnected()) {
          console.error('学堂入口未完成加载，可在 Edge 窗口检查。');
        }
      });
    });
  } finally {
    await browser.close();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(() => {
    console.error('无法启动或关闭独立的 Edge 诊断窗口。');
    process.exitCode = 1;
  });
}
