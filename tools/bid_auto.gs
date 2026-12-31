// 入札情報の自動更新
// Driveの「入札・公売・競売」フォルダを1時間ごとに見て、新しい「社内限定全データ」のJSONがあればページへ送る。
// 最初に「setup」を1回だけ実行する。
var FOLDER_ID = '1rdrwvPAt9y22dZEs2IqBGTlF8m4FUz1Y';
var FILE_WORD = '社内限定全データ';
var MAIL_TO = 'x19650315@gmail.com';
var PAGE = 'https://x19650315.github.io/slot/nyusatsu/';
var API = 'https://euraiowxipjwpcvjhacm.supabase.co/rest/v1/rpc/bid_put_key';
var CONFIG = 'https://x19650315.github.io/slot/tools/tamariba.js'; // 公開用の接続設定はここから読む（合言葉ではない）
var KINDS = ['purchase', 'work', 'schedule', 'history', 'interesting', 'prices', 'mercari', 'grants', 'sources', 'hints'];

function setup() {
  var p = PropertiesService.getScriptProperties();
  if (!p.getProperty('KEY')) p.setProperty('KEY', (Utilities.getUuid() + Utilities.getUuid()).replace(/-/g, ''));
  ScriptApp.getProjectTriggers().forEach(function (t) { if (t.getHandlerFunction() === 'check') ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('check').timeBased().everyHours(1).create();
  console.log('登録番号（この1行をClaudeに送ってください）: ' + hash_(p.getProperty('KEY')));
}

function check() {
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) return;
  try { check_(); } finally { lock.releaseLock(); }
}

function check_() {
  var p = PropertiesService.getScriptProperties(), file = newest_();
  if (!file) { console.log('JSONファイルがまだありません'); return; }
  var mark = file.getId() + '/' + file.getLastUpdated().getTime();
  if (p.getProperty('DONE') === mark) { console.log('新しいファイルはありません'); return; }
  if (p.getProperty('REFUSED') === mark) { console.log('前に取り込みを見送ったファイルのままです'); return; }

  var data, problem = '';
  try { data = JSON.parse(file.getBlob().getDataAsString('UTF-8').replace(/^\uFEFF/, '')); } catch (e) { problem = 'JSONとして読めません。'; }
  if (!problem) problem = look_(data, JSON.parse(p.getProperty('COUNTS') || 'null'));
  if (problem) {
    p.setProperty('REFUSED', mark);
    mail_('入札情報：新しいデータを取り込みませんでした', file.getName() + '\n' + problem + '\n\nページは前のデータのままです。統括に確認してください。');
    return;
  }

  var r, code = 0;
  try {
    var open = /SB_KEY = "([^"]+)"/.exec(UrlFetchApp.fetch(CONFIG).getContentText())[1];
    r = UrlFetchApp.fetch(API, { method: 'post', contentType: 'application/json', headers: { apikey: open },
      payload: JSON.stringify({ k: p.getProperty('KEY'), d: data }), muteHttpExceptions: true });
    code = r.getResponseCode();
  } catch (e) { code = 0; }
  if (code !== 200) {
    var n = Number(p.getProperty('FAILS') || 0) + 1;
    p.setProperty('FAILS', String(n));
    console.log('送れませんでした（' + code + '）。次の回にもう一度送ります');
    if (n === 3) mail_('入札情報：3回続けて更新できませんでした', '状態 ' + code + '。ページは前のデータのままです。Claudeに「入札の自動更新が止まった」と伝えてください。');
    return;
  }
  p.setProperties({ DONE: mark, FAILS: '0', COUNTS: JSON.stringify(counts_(data)) });
  console.log('更新しました: ' + file.getName() + ' ' + JSON.stringify(counts_(data)));
}

function newest_() {
  var it = DriveApp.getFolderById(FOLDER_ID).getFiles(), best = null;
  while (it.hasNext()) {
    var f = it.next(), name = f.getName();
    if (name.indexOf(FILE_WORD) < 0 || !/\.json$/i.test(name)) continue;
    if (!best || f.getLastUpdated() > best.getLastUpdated()) best = f;
  }
  return best;
}

function counts_(d) { var c = {}; KINDS.forEach(function (k) { c[k] = d[k].length; }); return c; }

// 問題があればその説明を返す。なければ空文字
function look_(d, before) {
  if (!d || typeof d !== 'object') return '中身の形が違います。';
  var missing = KINDS.filter(function (k) { return !Array.isArray(d[k]); });
  if (missing.length) return '足りない種類があります: ' + missing.join(', ');
  if (!before) return '';
  var now = counts_(d);
  // 過去結果と情報元は積み上がるものなので、2割以上減ったらおかしい
  var fell = ['history', 'sources'].filter(function (k) { return now[k] < before[k] * 0.8; });
  // ほかは終わった案件が外れることもあるので、10件以上あったものが0件になったときだけ止める
  KINDS.forEach(function (k) { if (fell.indexOf(k) < 0 && before[k] >= 10 && now[k] === 0) fell.push(k); });
  return fell.length ? '件数が急に減っています: ' + fell.map(function (k) { return k + ' ' + before[k] + '→' + now[k]; }).join(', ') : '';
}

function mail_(subject, body) { MailApp.sendEmail(MAIL_TO, subject, body + '\n\n' + PAGE); }

function hash_(s) {
  return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, s, Utilities.Charset.UTF_8)
    .map(function (b) { return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
}
