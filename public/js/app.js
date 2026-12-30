/* Hash router + top navigation. */
const ROUTES = [
  ['/login', Views.login, 'guest'],
  ['/register', Views.register, 'guest'],
  ['/google-profile', Views.googleProfile, 'guest'],
  ['/choose-track', Views.chooseTrack, 'student'],
  ['/privacy', Views.privacy, 'public'],
  ['/terms', Views.terms, 'public'],
  ['/about', Views.about, 'public'],
  ['/verify', Views.verify, 'guest'],
  ['/forgot', Views.forgot, 'guest'],
  ['/set-password', Views.setPassword, 'guest'],
  ['/verify-device', Views.verifyDevice, 'guest'],
  ['/', Views.home, 'student'],
  ['/practice', Views.practice, 'student'],
  ['/mistakes', Views.mistakes, 'student'],
  ['/competitions', Views.competitions, 'student'],
  ['/competition/:id', Views.competition, 'user'],
  ['/team', Views.team, 'student'],
  ['/planner', Views.planner, 'student'],
  ['/subscribe', Views.subscribe, 'student'],
  ['/offers', Views.offers, 'user'],
  ['/report', Views.report, 'student'],
  ['/devices', Views.devices, 'student'],
  ['/admin', Admin.dashboard, 'admin'],
  ['/admin/questions', Admin.questions, 'admin'],
  ['/admin/payments', Admin.payments, 'admin'],
  ['/admin/competitions', Admin.competitions, 'admin'],
  ['/admin/students', Admin.students, 'admin'],
  ['/admin/student/:id', Admin.student, 'admin'],
  ['/admin/subjects', Admin.subjects, 'admin'],
  ['/admin/plans', Admin.plans, 'admin'],
  ['/admin/teams', Admin.teams, 'admin'],
  ['/admin/products', Admin.products, 'admin'],
  ['/admin/announcements', Admin.announcements, 'admin'],
  ['/admin/settings', Admin.settings, 'admin'],
];

const NAV = {
  student: [['/', 'الرئيسية'], ['/practice', 'التدريب'], ['/mistakes', 'بنك الأخطاء'], ['/competitions', 'المسابقات'], ['/team', 'الفريق'],
    ['/planner', 'المذاكرة'], ['/subscribe', 'الاشتراك'], ['/offers', 'العروض']],
  admin: [['/admin', 'اللوحة'], ['/admin/questions', 'الأسئلة'], ['/admin/subjects', 'المواد'], ['/admin/students', 'الطلاب'],
    ['/admin/payments', 'المدفوعات'], ['/admin/plans', 'الباقات'], ['/admin/competitions', 'المسابقات'], ['/admin/teams', 'الفرق'],
    ['/admin/products', 'المنتجات'], ['/admin/announcements', 'الإعلانات'], ['/admin/settings', 'الإعدادات']],
};

function matchRoute(path) {
  for (const [pattern, view, access] of ROUTES) {
    const keys = [];
    const re = new RegExp(`^${pattern.replace(/:(\w+)/g, (_, k) => { keys.push(k); return '([^/]+)'; })}$`);
    const m = path.match(re);
    if (m) return { view, access, params: Object.fromEntries(keys.map((k, i) => [k, decodeURIComponent(m[i + 1])])) };
  }
  return null;
}

const Site = { name: 'منصة المذاكرة', pointsPerEgp: 100 };
async function loadSiteSettings() {
  try {
    const s = await API.get('/settings/public');
    Site.name = s.site_name || Site.name;
    Site.pointsPerEgp = s.ai_points_per_egp || Site.pointsPerEgp;
    Site.supportPhone = s.support_phone || '';
    Site.googleClientId = s.google_client_id || '';
    Site.trialDays = s.trial?.days || 0;
    document.title = Site.name;
  } catch { /* keep default */ }
}

/** Current theme: the student's choice, otherwise the device setting. */
const isDark = () => {
  const t = document.documentElement.getAttribute('data-theme');
  return t ? t === 'dark' : window.matchMedia('(prefers-color-scheme: dark)').matches;
};
const themeButton = () => `<button class="theme-toggle" id="theme" type="button" aria-label="${isDark() ? 'الوضع الفاتح' : 'الوضع الداكن'}" title="${isDark() ? 'الوضع الفاتح' : 'الوضع الداكن'}">${isDark() ? '☀️' : '🌙'}</button>`;
function toggleTheme() {
  const next = isDark() ? 'light' : 'dark';
  document.documentElement.setAttribute('data-theme', next);
  store.set('theme', next);
  const b = $('#theme');
  if (b) b.outerHTML = themeButton();
  $('#theme')?.addEventListener('click', toggleTheme);
}

function renderTopbar(path) {
  const u = State.user;
  const links = u ? NAV[u.role === 'admin' ? 'admin' : 'student'] : [];
  $('#topbar').innerHTML = `<div class="container topbar-inner">
    <a class="brand" href="#/"><img class="brand-logo" src="/img/logo.svg" alt="" width="30" height="30">${esc(Site.name)}</a>
    ${u ? `<nav class="nav">${links.map(([href, label]) => `<a href="#${href}" class="${href === path || (path.startsWith('/admin/student/') && href === '/admin/students') ? 'active' : ''}">${label}</a>`).join('')}</nav>
      <div class="user">${u.role === 'admin' ? '' : '<button class="theme-toggle bell" id="bell" type="button" aria-label="الإعلانات" title="الإعلانات">🔔<span class="bell-count" hidden></span></button>'}${themeButton()}<span class="mono">${esc(u.student_code || 'Admin')}</span><button class="btn tiny ghost" id="logout">خروج</button></div>`
    : `<nav class="nav"><a href="#/login">دخول</a><a href="#/register">حساب جديد</a></nav><div class="user">${themeButton()}</div>`}
  </div>`;
  $('#theme')?.addEventListener('click', toggleTheme);
  // The nav scrolls sideways when it doesn't fit: keep the current page's link visible.
  $('.nav a.active')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  $('#bell')?.addEventListener('click', openAnnouncements);
  refreshBell(false);
  refreshSupport(path);
  // Terms / privacy links at the bottom: inside the dashboard only (signed-in students and admins).
  const footer = $('.site-footer');
  if (footer) footer.hidden = !u;
  $('#logout')?.addEventListener('click', () => {
    API.setToken(null);
    State.user = null;
    State.subscription = null;
    bellCache = { at: 0, data: null }; // the next account starts with its own announcements
    supportCache = { at: 0, data: null };
    location.hash = '#/login';
  });
}

/**
 * The page a visitor was going to when they were asked to log in (a link to a competition sent on WhatsApp…): after
 * logging in they land there instead of the home page. A student who still has to pick a track picks it first.
 */
const AFTER_LOGIN_KEY = 'afterLogin';
function afterLogin() {
  const home = State.user?.role === 'admin' ? '#/admin' : '#/';
  if (State.user?.role === 'student' && State.needsTrack) return '#/choose-track';
  const saved = sessionStorage.getItem(AFTER_LOGIN_KEY);
  sessionStorage.removeItem(AFTER_LOGIN_KEY);
  return saved && /^#\/[\w\-/?=&%.]*$/.test(saved) && saved !== '#/choose-track' ? saved : home;
}

async function render() {
  Cleanup.forEach((fn) => fn());
  Cleanup.splice(1); // keep the permanent competition-timer cleanup, drop per-page ones
  closeModal();
  const [rawPath, rawQuery = ''] = (location.hash.slice(1) || '/').split('?');
  const path = rawPath || '/';
  const query = Object.fromEntries(new URLSearchParams(rawQuery));

  if (API.token && !State.user) {
    try { await State.refresh(); } catch { API.setToken(null); }
  }
  const route = matchRoute(path);
  const u = State.user;
  const home = u?.role === 'admin' ? '#/admin' : '#/';

  if (!route) { location.hash = home; return; }
  if (route.access === 'guest' && u) { location.hash = home; return; }
  if (route.access !== 'guest' && route.access !== 'public' && !u) {
    if (path !== '/') sessionStorage.setItem(AFTER_LOGIN_KEY, location.hash);
    location.hash = '#/login';
    return;
  }
  if (route.access === 'admin' && u.role !== 'admin') { location.hash = '#/'; return; }
  if (route.access === 'student' && u.role === 'admin') { location.hash = '#/admin'; return; }
  // A student picks their track (الهندسة / الطب / …) once, before studying.
  if (u?.role === 'student' && State.needsTrack && !['/choose-track', '/privacy', '/terms', '/about'].includes(path)) {
    location.hash = '#/choose-track';
    return;
  }

  renderTopbar(path);
  // Fresh element per navigation so listeners from the previous page never leak.
  const el = document.createElement('div');
  el.className = 'view';
  $('#app').replaceChildren(el);
  el.innerHTML = '<div class="loading">جارٍ التحميل…</div>';
  try {
    await route.view(el, route.params, query);
  } catch (err) {
    if (isSubError(err)) subscriptionWall(el, err);
    else el.innerHTML = `<div class="card center"><h2>حدثت مشكلة</h2><p class="muted">${esc(errorText(err))}</p>
      <button class="btn primary" data-retry>حاول مرة أخرى</button></div>`;
    $('[data-retry]', el)?.addEventListener('click', render);
  }
  window.scrollTo(0, 0);
}

window.addEventListener('hashchange', render);
loadSiteSettings().finally(render);
