/**
 * Unit test for the exponent / subscript formatter in public/js/ui.js (rich / normalizeMath).
 *   npm run test:math
 */
const fs = require('fs');
const path = require('path');

const src = fs.readFileSync(path.join(__dirname, '../public/js/ui.js'), 'utf8');
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
// eslint-disable-next-line no-eval
eval(src.slice(src.indexOf('const MATH_RUN'), src.indexOf('const fmtDate')));
const render = (t) => rich(t).replace(/<bdi[^>]*>|<\/bdi>/g, ''); // eslint-disable-line no-undef

const cases = [
  // [input, expected HTML (without the LTR wrapper)]
  ['10^8', '10<sup>8</sup>'],
  ['10 ^ 8', '10<sup>8</sup>'],
  ['10^-19', '10<sup>-19</sup>'],
  ['10^{-19}', '10<sup>-19</sup>'],
  ['x^(n+1)', 'x<sup>n+1</sup>'],
  ['10**8', '10<sup>8</sup>'],
  ['x**2 + 3', 'x<sup>2</sup> + 3'],
  ['10 أس 8', '10<sup>8</sup>'],
  ['س تربيع + ص تكعيب', 'س<sup>2</sup> + ص<sup>3</sup>'],
  ['3E+08 م/ث', '3×10<sup>8</sup> م/ث'],
  ['1.6e-19 كولوم', '1.6×10<sup>-19</sup> كولوم'],
  ['10<sup>8</sup>', '10<sup>8</sup>'],
  ['H<sub>2</sub>O', 'H<sub>2</sub>O'],
  ['10ˆ8', '10<sup>8</sup>'],
  ['10＾8', '10<sup>8</sup>'],
  ['H_2O و CO_2', 'H<sub>2</sub>O و CO<sub>2</sub>'],
  ['Fe_2O_3', 'Fe<sub>2</sub>O<sub>3</sub>'],
  ['نيوتن.م^2/كولوم^2.', 'نيوتن.م<sup>2</sup>/كولوم<sup>2</sup>.'],
  ['س^٢', 'س<sup>٢</sup>'],
  ['**مهم** 3×10^8', '<strong>مهم</strong> 3×10<sup>8</sup>'],
  ['الشحنة 1.6 × 10 ^ -19 كولوم', 'الشحنة 1.6×10<sup>-19</sup> كولوم'],
  ['3 x 10^8', '3×10<sup>8</sup>'],
  ['5 × 4 = 20', '5×4 = 20'],
  // must stay unchanged
  ['10⁸ جاهزة', '10⁸ جاهزة'],
  ['طريقة التربيع والأساس 5', 'طريقة التربيع والأساس 5'],
  ['CO2E5 كود', 'CO2E5 كود'],
  ['5 نيوتن', '5 نيوتن'],
];

let failed = 0;
for (const [input, expected] of cases) {
  const got = render(input);
  const pass = got === expected;
  if (!pass) failed++;
  console.log(`${pass ? '✅' : '❌'} ${input}  →  ${got}${pass ? '' : `   (expected ${expected})`}`);
}
for (const evil of ['<sup><img src=x onerror=alert(1)></sup>', '**<script>alert(1)</script>**', '10^{<b>x</b>}']) {
  const unsafe = /<(img|script|b)\b/i.test(rich(evil)); // eslint-disable-line no-undef
  if (unsafe) failed++;
  console.log(`${unsafe ? '❌ UNSAFE' : '✅ safe'}: ${evil}`);
}
// English / code inside Arabic text is kept left-to-right as one piece (brackets don't flip).
const ltr = [
  ['في لغة Python، ناتج print(10 // 3) هو:', ['Python', 'print(10 // 3)']],
  ['Integer (int)', ['Integer (int)']],
  ['راجع قانون F = m×a^2 كويس', ['F = m×a<sup>2</sup>']],
  ['لو x = 5، الشرط (x > 3 and x < 10) قيمته', ['x = 5', '(x &gt; 3 and x &lt; 10)']],
  ['**Note** مهم', ['Note']],
  ['تلزم لتحويل 36 g من الماء عند 50°C إلى بخار', ['36 g', '50°C']],
  ['90 kJ', ['90 kJ']],
  ['1.5×10^3 kJ', ['1.5×10<sup>3</sup> kJ']],
  ['السعة الحرارية 4.2 J/(g·°C) للماء', ['4.2 J/g·°C']],
  ['حل 15 سؤال في 3 ساعات', []],
  ['CH₄', ['CH₄']],
  ['الكثافة = (عدد الذرات × الكتلة الذرية ÷ N_a) ÷ a^3', ['N<sub>a</sub>', 'a<sup>3</sup>']],
  ['الكثافة ≈ 9.1 g/cm^3. (2.3 g/cm^3 بذرة واحدة، و4.5 بذرتين).', ['9.1 g/cm<sup>3</sup>', '2.3 g/cm<sup>3</sup>']],
  ['واحتراق الميثان CH₄ ΔH = −891 kJ/mol، و', ['CH₄', 'ΔH = −891 kJ/mol']],
  ['قيمة x = ΔH + 5 هنا', ['x = ΔH + 5']],
  ['سرعة تكوّن HI = 2 × سرعة اختفاء H₂', ['HI', 'H₂']],
  ['سرعة تكوّن HI = ½ × سرعة اختفاء H₂', ['HI', 'H₂']],
  ['سرعة تكوّن HI = سرعة اختفاء H₂', ['HI', 'H₂']],
  ['بمعلومية: H₂(g) + ½O₂(g) → H₂O(g) و ΔH = −242 kJ، و', ['H₂(g) + ½O₂(g) → H₂O(g)', 'ΔH = −242 kJ']],
  ['في التفاعل المتزن N₂O₄(g) ⇌ 2NO₂(g) و ΔH = −57 kJ، عند خفض', ['N₂O₄(g) ⇌ 2NO₂(g)', 'ΔH = −57 kJ']],
  ['الطول الموجي λ = 500 nm تقريبًا', ['λ = 500 nm']],
  ['−273°C', ['−273°C']],
  ['درجة الحرارة −5 درجات', ['−5']],
  ['من -10 إلى 20', ['-10']],
  ['الناتج 5 - 3 = 2', ['5 - 3 = 2']],
  ['4–5%', ['4–5%']],
  ['النسبة من 10-20% تقريبًا', ['10-20%']],
  ['50%', []],
  ['غاز CH₄ و CO₂', ['CH₄', 'CO₂']],
  ['المساحة 25 m²', ['25 m²']],
  ['شحنة الإلكترون 1.6×10⁻¹⁹ C', ['1.6×10⁻¹⁹ C']],
  ['(الكتل: H = 1.0، O = 16) — لأقرب رقم', ['H = 1.0', 'O = 16']],
  ['قيمة (x = 5) هنا', ['(x = 5)']],
];
for (const [input, runs] of ltr) {
  const html = rich(input); // eslint-disable-line no-undef
  const got = [...html.matchAll(/<bdi dir="ltr"(?: class="nw")?>(.*?)<\/bdi>(?![^<]*<\/bdi>)/g)].map((m) => m[1].replace(/<bdi[^>]*>|<\/bdi>/g, ''));
  const pass = JSON.stringify(got) === JSON.stringify(runs);
  if (!pass) failed++;
  console.log(`${pass ? '✅' : '❌'} LTR ${input}  →  ${JSON.stringify(got)}${pass ? '' : `   (expected ${JSON.stringify(runs)})`}`);
}
// Fractions: (numerator)/(denominator) and number/number → stacked; units, dates and code untouched.
const F = (n, d) => `<span class="frac"><span class="frac-num">${n}</span><span class="frac-den">${d}</span></span>`;
const fracs = [
  ['أبسط صورة للمقدار (٢س^٢ – ٣س – ٥)/(س^٢ + ٣س + ٢) هي:', `أبسط صورة للمقدار ${F('٢س<sup>٢</sup> – ٣س – ٥', 'س<sup>٢</sup> + ٣س + ٢')} هي:`],
  ['(x+1)/(x-1)', F('x+1', 'x-1')],
  ['٣/٤ + ١/٢', `${F('٣', '٤')} + ${F('١', '٢')}`],
  ['3/(x+2)', F('3', 'x+2')],
  ['2πr/l', F('2πr', 'l')],
  ['Δx/Δt', F('Δx', 'Δt')],
  ['10m/s', '10m/s'],
  ['μm/s', 'μm/s'],
  ['كم/س', 'كم/س'],
  ['((a+b))/(c)', F('(a+b)', 'c')],
  ['(س – ص)/س', F('س – ص', 'س')],
  ['١/س', F('١', 'س')],
  ['ن/٢ + ٣س/٤', `${F('ن', '٢')} + ${F('٣س', '٤')}`],
  ['س^٢/(س + ١)', F('س<sup>٢</sup>', 'س + ١')],
  ['٢س/(س + ٢)^٢', F('٢س', '(س + ٢)<sup>٢</sup>')],
  ['(س + ١)^٢/(س – ١)', F('(س + ١)<sup>٢</sup>', 'س – ١')],
  ['(x+1)^{2}/(x-1)^{3}', F('(x+1)<sup>2</sup>', '(x-1)<sup>3</sup>')],
  ['السرعة 72 كم/س', 'السرعة 72 كم/س'],
  ['(x+1)/(x-1)', F('x+1', 'x-1')],
  ['(4.2 J/(g·°C))', '(4.2 J/g·°C)'],
  ['4.2 J/(g·°C)', '4.2 J/g·°C'],
  ['41 kJ/(mol·K)', '41 kJ/mol·K'],
  ['السرعة 20 م/ث', 'السرعة 20 م/ث'],
  ['بتاريخ 2026/11/20', 'بتاريخ 2026/11/20'],
  ['ناتج print(10 // 3)', 'ناتج print(10 // 3)'],
];
for (const [input, expected] of fracs) {
  const got = render(input);
  const pass = got === expected;
  if (!pass) failed++;
  console.log(`${pass ? '✅' : '❌'} ${input}  →  ${got}${pass ? '' : `\n     expected ${expected}`}`);
}
// A whole reaction (with arrow) is one left-to-right piece.
const rx = rich('2H_2 + O_2 → 2H_2O'); // eslint-disable-line no-undef
const rxOk = /^<bdi dir="ltr"( class="nw")?>/.test(rx) && rx.endsWith('</bdi>') && render('2H_2 + O_2 → 2H_2O') === '2H<sub>2</sub> + O<sub>2</sub> → 2H<sub>2</sub>O';
if (!rxOk) failed++;
const dv = rich('كتلتها = 4×63.5 ÷ 6.0×10^23 = 4.23×10^-22 g، وحجمها'); // eslint-disable-line no-undef
const dvOk = /<bdi dir="ltr"( class="nw")?>4×63.5 ÷ /.test(dv) && dv.endsWith(' g</bdi>، وحجمها');
if (!dvOk) failed++;
console.log(`${dvOk ? '✅' : '❌'} division ÷ kept inside one LTR equation`);
console.log(`${rxOk ? '✅' : '❌'} reaction with arrow kept as one LTR piece`);
// Explanations: LaTeX / Markdown habits → the platform's notation.
const cleanCases = [
  ['$\\Delta H = \\frac{927}{2} = 463.5\\ \\text{kJ/mol}$', 'ΔH = (927)/(2) = 463.5 kJ/mol'],
  ['$2H_2 + O_2 \\rightarrow 2H_2O$', '2H_2 + O_2 → 2H_2O'],
  ['$-5^\\circ C$', '-5°C'],
  ['بها 4 ذرات: كتلتها = 4×63.5 g، وحجمها = 4.6 cm^3؛ الكثافة ≈ 9.1 g/cm^3. (2.3 بذرة واحدة، و4.5 بذرتين).',
    'بها 4 ذرات:\nكتلتها = 4×63.5 g،\nوحجمها = 4.6 cm^3؛\nالكثافة ≈ 9.1 g/cm^3.\n(2.3 بذرة واحدة، و 4.5 بذرتين).'],
  ['الناتج 9.1 g، وهو أكبر من 5', 'الناتج 9.1 g، وهو أكبر من 5'],
  ['### الحل', '**الحل**'],
  ['* خطوة أولى\n- خطوة ثانية\n-5 درجات', '• خطوة أولى\n• خطوة ثانية\n-5 درجات'],
  ['\\( x^{2} \\times 3 \\)', 'x^{2} × 3'],
  ['النسبة 2 -> 3', 'النسبة 2 → 3'],
];
for (const [input, expected] of cleanCases) {
  const got = cleanExplanation(input); // eslint-disable-line no-undef
  const pass = got === expected;
  if (!pass) failed++;
  console.log(`${pass ? '✅' : '❌'} clean ${JSON.stringify(input)} → ${JSON.stringify(got)}${pass ? '' : `  (expected ${JSON.stringify(expected)})`}`);
}
const boldOk = rich('**Note** مهم').startsWith('<strong>'); // eslint-disable-line no-undef
if (!boldOk) failed++;
console.log(`${boldOk ? '✅' : '❌'} bold kept around an LTR run`);
// Square roots: one radical (Arabic → mirrored, rtl), also inside a fraction; π with greekiso's isolate marks in a fraction.
const flat = (h) => h.replace(/<svg[\s\S]*?<\/svg>/g, '√').replace(/<bdi[^>]*>|<\/bdi>/g, '');
const sqrtChecks = [
  ['√٣', (h) => /^<span class="sqrt rtl" dir="rtl">√<span class="sqrt-body">٣<\/span><\/span>$/.test(h)],
  ['√x', (h) => h.includes('class="sqrt ltr"')],
  ['١/√٣', (h) => /^<span class="frac"><span class="frac-num">١<\/span><span class="frac-den"><span class="sqrt rtl"/.test(h)],
  ['٢√٣', (h) => h.startsWith('٢<span class="sqrt rtl"')],
  ['√(س + ١)', (h) => h.includes('<span class="sqrt-body">س + ١</span>')],
  ['√(√٢)', (h) => (h.match(/class="sqrt /g) || []).length === 2 && !/[\uE000-\uEFFF]/.test(h)],
  ['ظا(−\u2068π\u2069/٦)', (h) => h.includes('<span class="frac-num">\u2068π\u2069</span><span class="frac-den">٦</span>')],
  ['جذر ٥', (h) => h === 'جذر ٥'],
  // Audit of the bank (Dec 2026): forms that showed wrong on the platform
  ['ω = 2π/T', (h) => /^<bdi[^>]*>ω = <span class="frac">/.test(rich('ω = 2π/T'))], // eslint-disable-line no-undef
  ['٢٧^{٢/٣}', (h) => h.includes('<sup>٢/٣</sup>') && !h.includes('frac')],
  ['(−١)^{ن − ١}/(٢ن + ١)', (h) => h.includes('<span class="frac-num">(−١)<sup>ن − ١</sup></span>')],
  ['η = P_مفيدة / P_داخلة', (h) => h.includes('P<sub>مفيدة</sub>') && !h.includes('_')],
  ['W_out = PΔV', (h) => h.includes('W<sub>out</sub>')],
  ['ناتج عدم تربيع [Ag⁺]', (h) => !h.includes('<sup>')],
  ['g/4π²', (h) => h.includes('<span class="frac-den">4π²</span>')],
  ['E = |ΔV/Δx|', () => /^<bdi[^>]*>E = \|<span class="frac">.*\|<\/bdi>$/.test(rich('E = |ΔV/Δx|'))], // eslint-disable-line no-undef
  ['مادتان A وB', (h) => h.endsWith('و B')],
  ['فإن μ(س) =', (h) => h.includes('\u2068μ\u2069(س)')],
  ['(بج)^٢ = ١٣ ⇐ بج = جأ', (h) => h.startsWith('(ب\u200Cج)<sup>') && h.endsWith('ب\u200Cج = ج\u200Cأ')],
  ['جا^٢س + جتا^٢س = ١، عدد = ٥', (h) => !h.includes('\u200C')],
  ['طول القطعة جد يساوي:', (h) => h.includes('ج\u200Cد')],
  ['المعادلة أس + بص + ج = ٠', (h) => h.includes('أ\u200Cس + ب\u200Cص')],
  ['أس أ + أس ب = ن', (h) => !h.includes('\u200C')],
  ['أب يلاحظ شغف ابنه', (h) => !h.includes('\u200C')],
  ['(أصل) ثابت = 500', (h) => !h.includes('\u200C')],
  ['الفقرة 3: "it is" يعني', () => rich('الفقرة 3: "it is" يعني').startsWith('الفقرة 3: <bdi')], // eslint-disable-line no-undef
];
for (const [input, test] of sqrtChecks) {
  const got = flat(rich(input)); // eslint-disable-line no-undef
  const pass = test(got);
  if (!pass) failed++;
  console.log(`${pass ? '✅' : '❌'} sqrt ${JSON.stringify(input)}${pass ? '' : ` → ${got}`}`);
}
console.log(failed ? `\n${failed} failed` : `\n🎉 all ${cases.length + ltr.length + fracs.length + cleanCases.length + sqrtChecks.length + 6} math checks passed`);
process.exit(failed ? 1 : 0);
