const db = require('../config/db');
const { forbidden } = require('../utils/errors');
const { getSettings } = require('../services/settings.service');

const FEATURE_NAMES = {
  ai_explanations: 'الشرح بالذكاء الاصطناعي',
  past_exams: 'أسئلة الامتحانات السابقة',
  practice: 'التدريب',
  mistakes_bank: 'بنك الأخطاء',
  competitions: 'المسابقات',
  parent_reports: 'تقارير ولي الأمر',
  priority_support: 'خدمة العملاء عبر واتساب',
};

/**
 * The free trial as a subscription-like object (plan_code 'trial'), or null: trial off, not a student, the student
 * already had a subscription, or the trial days are over. The trial starts the first time it's checked.
 */
async function getTrial(userId) {
  const s = await getSettings();
  if (!s.trial_enabled) return null;
  const { rows: [u] } = await db.query(
    `SELECT role, trial_started_at, EXISTS (SELECT 1 FROM subscriptions WHERE user_id = $1) AS had_sub FROM users WHERE id = $1`, [userId]);
  if (!u || u.role !== 'student' || u.had_sub) return null;
  let start = u.trial_started_at;
  if (!start) {
    ({ rows: [{ trial_started_at: start }] } = await db.query(
      `UPDATE users SET trial_started_at = COALESCE(trial_started_at, now()) WHERE id = $1 RETURNING trial_started_at`, [userId]));
  }
  const ends = new Date(new Date(start).getTime() + s.trial_days * 86400000);
  if (ends <= new Date()) return null;
  return {
    id: null, plan_code: 'trial', trial: true, name_ar: 'تجربة مجانية', starts_at: start, ends_at: ends, rank: 0,
    features: s.trial_features, ai_limit: s.trial_ai_limit,
  };
}

async function getActiveSubscription(userId) {
  const { rows } = await db.query(
    `SELECT s.id, s.plan_code, s.starts_at, s.ends_at, p.name_ar, p.features, p.rank
       FROM subscriptions s JOIN plans p ON p.code = s.plan_code
      WHERE s.user_id = $1 AND s.status = 'active' AND now() BETWEEN s.starts_at AND s.ends_at
      ORDER BY p.rank DESC, s.ends_at DESC
      LIMIT 1`,
    [userId],
  );
  return rows[0] || getTrial(userId);
}

/**
 * Requires an active subscription. Optionally require a specific feature flag from plans.features
 * e.g. requireSubscription('past_exams'). Admins bypass.
 */
const requireSubscription = (feature) => async (req, res, next) => {
  if (req.user.role === 'admin') return next();
  const sub = await getActiveSubscription(req.user.id);
  if (!sub) {
    const { rows: [u] } = await db.query(`SELECT trial_started_at FROM users WHERE id = $1`, [req.user.id]);
    throw forbidden(u?.trial_started_at ? 'انتهت التجربة المجانية — اشترك لتكمل المذاكرة' : 'هذه الميزة تتطلب اشتراكاً فعالاً', 'SUBSCRIPTION_REQUIRED');
  }
  if (feature && !sub.features?.[feature]) {
    // Name the cheapest plan that includes the feature: "يلزم اشتراك Premium …".
    const { rows: [plan] } = await db.query(
      `SELECT code, name_ar FROM plans WHERE is_active AND (features ->> $1)::boolean ORDER BY rank, price_egp LIMIT 1`, [feature]);
    const what = FEATURE_NAMES[feature] ? ` لاستخدام ${FEATURE_NAMES[feature]}` : '';
    if (sub.trial) throw forbidden(`${FEATURE_NAMES[feature] || 'هذه الميزة'} غير متاح في التجربة المجانية — اشترك${plan ? ` في باقة ${plan.name_ar}` : ''} لاستخدامه`,
      'PLAN_UPGRADE_REQUIRED', plan ? { plan_code: plan.code, plan_name: plan.name_ar } : undefined);
    throw forbidden(plan ? `يلزم اشتراك ${plan.name_ar}${what}` : 'هذه الميزة غير متاحة في باقتك الحالية — قم بالترقية',
      'PLAN_UPGRADE_REQUIRED', plan ? { plan_code: plan.code, plan_name: plan.name_ar } : undefined);
  }
  req.subscription = sub;
  next();
};

module.exports = { getActiveSubscription, requireSubscription };
