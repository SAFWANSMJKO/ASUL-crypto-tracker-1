// AŞŪL Crypto Tracker (Flutter) | Developer: SAFWAN
// Paste an on-chain address, see what you still hold (FIFO), when you bought, price then and now, profit/loss.
// No accounts, no API keys. Everything is stored on the phone.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ============================================================================
// 1. Coins and networks
// ============================================================================
class Coin {
  final String id, sym, name;
  final Color color;
  final String? bn; // Binance trading pair base, e.g. BTC -> BTCUSDT
  const Coin(this.id, this.sym, this.name, this.color, [this.bn]);
}

const coins = <String, Coin>{
  'bitcoin': Coin('bitcoin', 'BTC', 'Bitcoin', Color(0xfff7931a), 'BTC'),
  'ethereum': Coin('ethereum', 'ETH', 'Ethereum', Color(0xff627eea), 'ETH'),
  'binancecoin': Coin('binancecoin', 'BNB', 'BNB', Color(0xfff0b90b), 'BNB'),
  'solana': Coin('solana', 'SOL', 'Solana', Color(0xff9945ff), 'SOL'),
  'near': Coin('near', 'NEAR', 'NEAR', Color(0xff00c08b), 'NEAR'),
  'litecoin': Coin('litecoin', 'LTC', 'Litecoin', Color(0xff345d9d), 'LTC'),
  'dogecoin': Coin('dogecoin', 'DOGE', 'Dogecoin', Color(0xffc2a633), 'DOGE'),
  'tron': Coin('tron', 'TRX', 'TRON', Color(0xffeb0029), 'TRX'),
  'polygon-ecosystem-token': Coin('polygon-ecosystem-token', 'POL', 'Polygon', Color(0xff8247e5), 'POL'),
  'avalanche-2': Coin('avalanche-2', 'AVAX', 'Avalanche', Color(0xffe84142), 'AVAX'),
  'chainlink': Coin('chainlink', 'LINK', 'Chainlink', Color(0xff2a5ada), 'LINK'),
  'tether': Coin('tether', 'USDT', 'Tether', Color(0xff26a17b)),
  'usd-coin': Coin('usd-coin', 'USDC', 'USD Coin', Color(0xff2775ca)),
  'dai': Coin('dai', 'DAI', 'Dai', Color(0xfff5ac37)),
};
const stable = {'tether', 'usd-coin', 'dai'};

const netNames = {
  'btc': 'Bitcoin', 'ltc': 'Litecoin', 'doge': 'Dogecoin', 'sol': 'Solana', 'near': 'NEAR', 'trx': 'Tron',
  'eth': 'Ethereum', 'bsc': 'BNB Chain', 'pol': 'Polygon', 'avax': 'Avalanche',
};
const nativeOf = {
  'btc': 'bitcoin', 'ltc': 'litecoin', 'doge': 'dogecoin', 'sol': 'solana', 'near': 'near', 'trx': 'tron',
  'eth': 'ethereum', 'bsc': 'binancecoin', 'pol': 'polygon-ecosystem-token', 'avax': 'avalanche-2',
};

class EvmNet {
  final int chain;
  final List<String> rpc;
  const EvmNet(this.chain, this.rpc);
}

const evm = <String, EvmNet>{
  'eth': EvmNet(1, ['https://ethereum-rpc.publicnode.com', 'https://eth.llamarpc.com', 'https://eth.drpc.org']),
  'bsc': EvmNet(56, ['https://bsc-rpc.publicnode.com', 'https://bsc-dataseed.bnbchain.org', 'https://bsc.drpc.org']),
  'pol': EvmNet(137, ['https://polygon-bor-rpc.publicnode.com', 'https://polygon-rpc.com']),
  'avax': EvmNet(43114, ['https://avalanche-c-chain-rpc.publicnode.com', 'https://api.avax.network/ext/bc/C/rpc']),
};

// Only native coins are tracked (no tokens, no stablecoins), so this list is intentionally empty.
const tokens = <List<Object>>[];

const btcApis = ['https://blockstream.info/api', 'https://mempool.space/api'];
const ltcApis = ['https://litecoinspace.org/api'];
const solRpc = ['https://solana-rpc.publicnode.com', 'https://api.mainnet-beta.solana.com'];
const nearRpc = ['https://free.rpc.fastnear.com', 'https://rpc.fastnear.com'];

// ============================================================================
// 2. Address detection
// ============================================================================
const _b58 = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
List<int>? b58decode(String s) {
  BigInt n = BigInt.zero;
  for (final c in s.split('')) {
    final i = _b58.indexOf(c);
    if (i < 0) return null;
    n = n * BigInt.from(58) + BigInt.from(i);
  }
  final out = <int>[];
  while (n > BigInt.zero) {
    out.insert(0, (n & BigInt.from(255)).toInt());
    n = n >> 8;
  }
  final lead = s.length - s.replaceFirst(RegExp(r'^1+'), '').length;
  return [...List.filled(lead, 0), ...out];
}

String baseOf(String root) => root.split('#').first;
String selOf(String root) => root.contains('#') ? root.split('#')[1] : '';

String normAddr(String raw) {
  var a = raw.trim().replaceFirst(RegExp(r'^(bitcoin|ethereum|solana|litecoin|dogecoin|tron|near|bnb|binance|polygon|avalanche):', caseSensitive: false), '');
  a = a.split(RegExp(r'[?@#]')).first;
  if (RegExp(r'^(bc1|ltc1|0x)', caseSensitive: false).hasMatch(a) || a.toLowerCase().endsWith('.near')) return a.toLowerCase();
  return a;
}

/// returns evm | btc | ltc | doge | sol | near | trx | null
String? kindOf(String root) {
  final a = baseOf(root);
  if (RegExp(r'^0x[0-9a-f]{40}$').hasMatch(a)) return 'evm';
  if (RegExp(r'^bc1[a-z0-9]{25,87}$').hasMatch(a)) return 'btc';
  if (RegExp(r'^ltc1[a-z0-9]{25,87}$').hasMatch(a)) return 'ltc';
  if (RegExp(r'^(([a-z0-9_-]+\.)+near|[0-9a-f]{64})$').hasMatch(a)) return 'near';
  if (RegExp(r'^[1-9A-HJ-NP-Za-km-z]{25,44}$').hasMatch(a)) {
    final b = b58decode(a);
    if (b == null) return null;
    if (b.length == 32) return 'sol';
    if (b.length == 25) {
      const m = {0: 'btc', 5: 'btc', 48: 'ltc', 50: 'ltc', 30: 'doge', 22: 'doge', 65: 'trx'};
      return m[b[0]];
    }
  }
  return null;
}

List<String> netsOf(String root) {
  final k = kindOf(root);
  if (k == 'evm') {
    final s = selOf(root);
    return s.isNotEmpty && evm.containsKey(s) ? [s] : evm.keys.toList();
  }
  return k == null ? [] : [k];
}

// key of one holding: net|coin|address
String keyOf(String net, String coin, String addr) => '$net|$coin|$addr';
List<String> keysOf(String root) {
  final b = baseOf(root);
  final out = <String>[];
  for (final n in netsOf(root)) {
    out.add(keyOf(n, nativeOf[n]!, b));
    for (final t in tokens) {
      if (t[0] == n) out.add(keyOf(n, t[1] as String, b));
    }
  }
  return out;
}

String coinOfKey(String k) => k.split('|')[1];
String netOfKey(String k) => k.split('|')[0];
String addrOfKey(String k) => k.split('|')[2];

// ============================================================================
// 3. Data model and storage
// ============================================================================
class Lot {
  int t; // ms: the exact moment the coins arrived on the address
  double qty, usd; // usd = price per coin at that moment
  String h; // transaction hash
  Lot(this.t, this.qty, this.usd, [this.h = '']);
  Map<String, dynamic> toJson() => {'t': t, 'q': qty, 'p': usd, 'h': h};
  static Lot fromJson(Map j) => Lot(j['t'], (j['q'] as num).toDouble(), (j['p'] as num).toDouble(), '${j['h'] ?? ''}');
}

/// A withdrawal: coins that left the address. Kept exactly as it was at that moment (never re-priced).
class Wd {
  int t;
  double qty, usd; // usd = price per coin at that moment
  String h;
  Wd(this.t, this.qty, this.usd, [this.h = '']);
  Map<String, dynamic> toJson() => {'t': t, 'q': qty, 'p': usd, 'h': h};
  static Wd fromJson(Map j) => Wd(j['t'], (j['q'] as num).toDouble(), (j['p'] as num).toDouble(), '${j['h'] ?? ''}');
}

/// One movement on an address: positive = arrived, negative = left.
class Mv {
  final int t;
  final double q;
  final String h;
  final bool fee; // only a network fee left (no real withdrawal)
  final double? sent; // the amount really sent out, without the fee
  const Mv(this.t, this.q, [this.h = '', this.fee = false, this.sent]);
}

class HistoryResult {
  final List<Lot> lots;
  final List<Wd> wd;
  HistoryResult(this.lots, this.wd);
}

/// A BNB receipt typed in by hand (only for BNB that arrived through a swap and could not be read automatically).
class ManualLot {
  int t; // ms
  String qty; // exactly as typed, every digit
  String h;
  ManualLot(this.t, this.qty, this.h);
  Map<String, dynamic> toJson() => {'t': t, 'q': qty, 'h': h};
  static ManualLot fromJson(Map j) => ManualLot(j['t'], '${j['q']}', '${j['h'] ?? ''}');
}

class Hold {
  double qty;
  List<Lot>? lots; // null = history not read (yet / not supported)
  List<Wd> wd = [];
  bool wdRead = false;
  List<ManualLot> manual = [];
  int errAt = 0;
  String? err;
  Hold(this.qty, [this.lots, this.err]);
  Map<String, dynamic> toJson() => {'q': qty, 'l': lots?.map((e) => e.toJson()).toList(), 'e': err, 'w': wd.map((e) => e.toJson()).toList(), 'wr': wdRead, 'm': manual.map((e) => e.toJson()).toList()};
  static Hold fromJson(Map j) {
    final h = Hold((j['q'] as num).toDouble(), (j['l'] as List?)?.map((e) => Lot.fromJson(e)).toList(), j['e']);
    h.wd = ((j['w'] as List?) ?? []).map((e) => Wd.fromJson(e)).toList();
    h.wdRead = j['wr'] == true;
    h.manual = ((j['m'] as List?) ?? []).map((e) => ManualLot.fromJson(e)).toList();
    return h;
  }
}

class Wallet {
  String id, name;
  List<String> roots;
  Wallet(this.id, this.name, this.roots);
  Map<String, dynamic> toJson() => {'id': id, 'n': name, 'r': roots};
  static Wallet fromJson(Map j) => Wallet(j['id'], j['n'], List<String>.from(j['r']));
}

const currencies = {'usd': '\$', 'inr': '₹', 'aed': 'AED ', 'sar': 'SAR '};

class Quote {
  double usd;
  double chg;
  Quote(this.usd, this.chg);
}

const ranges = ['24H', '1W', '1M', '3M', '6M', '1Y', 'ALL'];
const rangeDays = {'24H': 1, '1W': 7, '1M': 30, '3M': 90, '6M': 180, '1Y': 365, 'ALL': 0};

class AppState extends ChangeNotifier {
  late SharedPreferences sp;
  List<Wallet> wallets = [];
  Map<String, Hold> holds = {};
  Map<String, Quote> quotes = {};
  Map<String, double> fx = {'usd': 1, 'inr': 84, 'aed': 3.6725, 'sar': 3.75};
  Map<String, List<List<num>>> daily = {}; // coin -> [[dayStartMs, close]]
  String cur = 'usd', theme = 'auto', selected = 'all', range = 'ALL';
  bool hide = false, busy = false, sinceBought = false;
  String problem = '';
  Timer? _timer;
  int _clock = 0;

  Future<void> init() async {
    sp = await SharedPreferences.getInstance();
    try {
      wallets = (jsonDecode(sp.getString('wallets') ?? '[]') as List).map((e) => Wallet.fromJson(e)).toList();
      final h = jsonDecode(sp.getString('holds') ?? '{}') as Map;
      holds = h.map((k, v) => MapEntry(k as String, Hold.fromJson(v)));
      final q = jsonDecode(sp.getString('quotes') ?? '{}') as Map;
      quotes = q.map((k, v) => MapEntry(k as String, Quote((v[0] as num).toDouble(), (v[1] as num).toDouble())));
      final f = sp.getString('fx');
      if (f != null) fx = (jsonDecode(f) as Map).map((k, v) => MapEntry(k as String, (v as num).toDouble()));
    } catch (_) {}
    cur = sp.getString('cur') ?? 'usd';
    theme = sp.getString('theme') ?? 'auto';
    selected = sp.getString('sel') ?? 'all';
    hide = sp.getBool('hide') ?? false;
    sinceBought = sp.getBool('sb') ?? false;
    range = sp.getString('range') ?? 'ALL';
    if (selected != 'all' && !wallets.any((w) => w.id == selected)) selected = 'all';
    notifyListeners();
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (wallets.isNotEmpty && !busy) refresh();
    });
  }

  void save() {
    sp.setString('wallets', jsonEncode(wallets.map((e) => e.toJson()).toList()));
    sp.setString('holds', jsonEncode(holds.map((k, v) => MapEntry(k, v.toJson()))));
    sp.setString('quotes', jsonEncode(quotes.map((k, v) => MapEntry(k, [v.usd, v.chg]))));
    sp.setString('fx', jsonEncode(fx));
    sp.setString('cur', cur);
    sp.setString('theme', theme);
    sp.setString('sel', selected);
    sp.setBool('hide', hide);
    sp.setBool('sb', sinceBought);
    sp.setString('range', range);
  }

  void set(void Function() f) {
    f();
    save();
    notifyListeners();
  }

  // ---- views over the data -------------------------------------------------
  List<String> get roots => (selected == 'all' ? wallets : wallets.where((w) => w.id == selected)).expand((w) => w.roots).toList();
  List<String> get bscKeys => wallets.expand((w) => w.roots).expand(keysOf).where((k) => netOfKey(k) == 'bsc' && (holds[k]?.qty ?? 0) > 0).toSet().toList();
  List<String> get keys => roots.expand(keysOf).where((k) => (holds[k]?.qty ?? 0) > 0).toList();
  double get rate => fx[cur] ?? 1.0;
  double price(String id) => stable.contains(id) && quotes[id] == null ? 1.0 : (quotes[id]?.usd ?? 0.0);

  /// current holdings merged per coin
  List<AssetRow> get assets {
    final m = <String, AssetRow>{};
    for (final k in keys) {
      final id = coinOfKey(k), h = holds[k]!;
      final r = m.putIfAbsent(id, () => AssetRow(id));
      r.qty += h.qty;
      if (h.lots != null) {
        r.known = true;
        for (final l in h.lots!) {
          r.cost += l.qty * l.usd;
          r.lotQty += l.qty;
          r.lots.add(l);
        }
      }
    }
    for (final r in m.values) {
      r.value = r.qty * price(r.id);
      r.current = r.lotQty * price(r.id);
      r.chg = quotes[r.id]?.chg ?? 0.0;
    }
    final l = m.values.toList()..sort((a, b) => b.value.compareTo(a.value));
    return l;
  }

  double get total => assets.fold(0.0, (s, a) => s + a.value);
  double get cost => assets.fold(0.0, (s, a) => s + (a.known ? a.cost : 0));
  double get valueKnown => assets.fold(0.0, (s, a) => s + (a.known ? a.lotQty * price(a.id) : 0));

  // ---- refresh -------------------------------------------------------------
  Future<void> refresh() async {
    if (busy) return;
    busy = true;
    notifyListeners();
    final errors = <String>[];
    try {
      await Net.prices(this);
    } catch (e) {
      errors.add('Prices: $e');
    }
    try {
      await Net.rates(this);
    } catch (_) {}
    for (final root in wallets.expand((w) => w.roots).toList()) {
      await Future.wait(netsOf(root).map((net) async {
        try {
          final now = await Net.balances(net, baseOf(root));
          for (final k in now.keys) {
            final old = holds[k];
            final q = now[k]!;
            if (old != null && (old.qty - q).abs() < 1e-12 && old.lots != null && old.wdRead) continue;
            // a history that just failed is tried again after a minute, not on every refresh
            if (old != null && old.err != null && old.lots == null && (old.qty - q).abs() < 1e-12 && DateTime.now().millisecondsSinceEpoch - old.errAt < 60000) continue;
            if (q <= 0) {
              // nothing held here now: only the withdrawals (coins that left earlier) are still interesting
              final e = Hold(0, [], null)..wd = old?.wd ?? [];
              holds[k] = e;
              try {
                final r = await Net.history(this, k, 0, known: e.wd);
                e.wd = r.wd;
              } catch (_) {}
              e.wdRead = true;
              continue;
            }
            final h = Hold(q, old?.lots)
              ..wd = old?.wd ?? []
              ..manual = old?.manual ?? [];
            holds[k] = h;
            try {
              final r = await Net.history(this, k, q, known: h.wd);
              h.lots = r.lots;
              h.wd = r.wd;
              h.wdRead = true;
              h.err = null;
            } on UnsupportedError {
              h.lots = null;
            } catch (e) {
              if (netOfKey(k) == 'bsc' && h.manual.isNotEmpty) {
                // BNB that arrived through a swap and could not be read: the entries typed in by hand are used
                try {
                  h.lots = await Net.manualLots(this, coinOfKey(k), h.manual, q);
                  h.err = null;
                  h.wdRead = true;
                  continue;
                } catch (_) {}
              }
              h.err = e.toString();
              h.errAt = DateTime.now().millisecondsSinceEpoch;
            }
          }
        } catch (e) {
          errors.add('${netNames[net]}: $e');
        }
      }));
    }
    for (final a in assets) {
      try {
        await Net.loadDaily(this, a.id);
      } catch (_) {}
    }
    busy = false;
    problem = errors.isEmpty ? '' : '${errors.toSet().join('\n')}\nShowing the last known figures.';
    save();
    notifyListeners();
  }

  // ---- series for the chart -------------------------------------------------
  /// portfolio value (and invested amount) per day, in USD
  List<ChartPt> series() {
    final lots = <MapEntry<String, Lot>>[];
    for (final k in keys) {
      for (final l in holds[k]!.lots ?? <Lot>[]) {
        lots.add(MapEntry(coinOfKey(k), l));
      }
    }
    if (lots.isEmpty) return [];
    final first = lots.map((e) => e.value.t).reduce(math.min);
    final now = DateTime.now().millisecondsSinceEpoch;
    final days = rangeDays[range]!;
    var from = days == 0 ? first : math.max(first, now - days * 86400000);
    if (range == '24H') from = now - 86400000;
    final pts = <ChartPt>[];
    final step = range == '24H' ? 3600000 : 86400000;
    for (var t = from; t <= now; t += step) {
      var v = 0.0, c = 0.0;
      for (final e in lots) {
        if (e.value.t > t) continue;
        v += e.value.qty * Net.priceAt(this, e.key, t);
        c += e.value.qty * e.value.usd;
      }
      pts.add(ChartPt(t, v, c));
    }
    double v = 0, c = 0;
    for (final e in lots) {
      v += e.value.qty * price(e.key);
      c += e.value.qty * e.value.usd;
    }
    pts.add(ChartPt(now, v, c));
    return pts;
  }

  // ---- wallets -------------------------------------------------------------
  Wallet? walletOf(String root) {
    for (final w in wallets) {
      if (w.roots.contains(root)) return w;
    }
    return null;
  }

  void addRoots(List<String> add, String? walletId) {
    Wallet? w = wallets.cast<Wallet?>().firstWhere((e) => e!.id == walletId, orElse: () => null);
    if (w == null) {
      w = Wallet('w${DateTime.now().millisecondsSinceEpoch}', 'Wallet ${wallets.length + 1}', []);
      wallets.add(w);
    }
    for (final r in add) {
      if (!w.roots.contains(r)) w.roots.add(r);
    }
    selected = w.id;
    save();
    notifyListeners();
  }

  void removeRoot(String root) {
    for (final w in wallets) {
      w.roots.remove(root);
    }
    for (final k in keysOf(root)) {
      holds.remove(k);
    }
    save();
    notifyListeners();
  }

  void removeWallet(String id) {
    final w = wallets.firstWhere((e) => e.id == id);
    for (final r in w.roots) {
      for (final k in keysOf(r)) {
        holds.remove(k);
      }
    }
    wallets.removeWhere((e) => e.id == id);
    if (selected == id) selected = 'all';
    save();
    notifyListeners();
  }
}

class AssetRow {
  final String id;
  double qty = 0, value = 0, cost = 0, lotQty = 0, chg = 0;
  bool known = false;
  List<Lot> lots = [];
  AssetRow(this.id);
  double current = 0; // value of the part we know the buy price of
  double get gain => known ? current - cost : 0.0;
  double get pct => cost > 0 ? gain / cost * 100 : 0.0;
}

class ChartPt {
  final int t;
  final double value, cost;
  ChartPt(this.t, this.value, this.cost);
}

// ============================================================================
// 4. Network: prices, balances, history (free public servers, no keys)
// ============================================================================
class Net {
  static final _c = http.Client();

  static Future<dynamic> getJson(String url) async {
    final r = await _c.get(Uri.parse(url), headers: {'accept': 'application/json'}).timeout(const Duration(seconds: 15));
    if (r.statusCode == 429) throw 'server busy (429)';
    if (r.statusCode >= 400) throw 'server error (${r.statusCode})';
    return jsonDecode(r.body);
  }

  static Future<dynamic> postJson(String url, Object body) async {
    final r = await _c
        .post(Uri.parse(url), headers: {'content-type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode >= 400) throw 'server error (${r.statusCode})';
    return jsonDecode(r.body);
  }

  static Future<T> firstOk<T>(List<String> hosts, Future<T> Function(String) f) async {
    Object? last;
    for (final h in hosts) {
      try {
        return await f(h);
      } catch (e) {
        last = e;
      }
    }
    throw last ?? 'no server answered';
  }

  // ---- prices: Binance live market data first, CoinGecko for the rest ------
  static Future<void> prices(AppState s) async {
    final ids = coins.keys.toList();
    final got = <String>{};
    final pairs = ids.where((i) => coins[i]!.bn != null).toList();
    final q = Uri.encodeComponent(jsonEncode(pairs.map((i) => '${coins[i]!.bn}USDT').toList()));
    for (final host in ['https://data-api.binance.vision', 'https://api.binance.com']) {
      try {
        final j = await getJson('$host/api/v3/ticker/24hr?symbols=$q') as List;
        for (final t in j) {
          final id = pairs.firstWhere((i) => '${coins[i]!.bn}USDT' == t['symbol'], orElse: () => '');
          if (id.isEmpty) continue;
          final p = double.tryParse('${t['lastPrice']}') ?? 0.0;
          if (p > 0) {
            s.quotes[id] = Quote(p, double.tryParse('${t['priceChangePercent']}') ?? 0.0);
            got.add(id);
          }
        }
        break;
      } catch (_) {}
    }
    final rest = ids.where((i) => !got.contains(i) && !stable.contains(i)).toList();
    if (rest.isNotEmpty) {
      final j = await getJson('https://api.coingecko.com/api/v3/simple/price?ids=${rest.join(',')}&vs_currencies=usd&include_24hr_change=true');
      for (final id in rest) {
        final v = j[id];
        if (v != null && v['usd'] != null) s.quotes[id] = Quote((v['usd'] as num).toDouble(), ((v['usd_24h_change'] ?? 0) as num).toDouble());
      }
    }
  }

  static DateTime? _ratesAt;
  static Future<void> rates(AppState s) async {
    if (_ratesAt != null && DateTime.now().difference(_ratesAt!).inMinutes < 60) return;
    final j = await getJson('https://open.er-api.com/v6/latest/USD');
    final r = j['rates'] as Map;
    for (final c in ['INR', 'AED', 'SAR']) {
      if (r[c] != null) s.fx[c.toLowerCase()] = (r[c] as num).toDouble();
    }
    _ratesAt = DateTime.now();
  }

  // ---- daily history (Binance klines, up to 1000 days) ----------------------
  static Future<void> loadDaily(AppState s, String id) async {
    if (s.daily.containsKey(id) || stable.contains(id)) return;
    final bn = coins[id]?.bn;
    if (bn == null) return;
    final j = await getJson('https://data-api.binance.vision/api/v3/klines?symbol=${bn}USDT&interval=1d&limit=1000') as List;
    s.daily[id] = j.map<List<num>>((k) => [k[0] as int, double.parse('${k[4]}')]).toList();
  }

  // Price of the coin at the very minute it arrived (Binance 1-minute candle); falls back to the daily series.
  static final Map<String, double> _minute = {};
  static Future<double> exactPrice(AppState s, String id, int t) async {
    final bn = coins[id]?.bn;
    if (bn == null || stable.contains(id)) return priceAt(s, id, t);
    final key = '$id:${t ~/ 60000}';
    final hit = _minute[key];
    if (hit != null) return hit;
    for (final host in const ['https://data-api.binance.vision', 'https://api.binance.com']) {
      try {
        final j = await getJson('$host/api/v3/klines?symbol=${bn}USDT&interval=1m&startTime=${t ~/ 60000 * 60000}&limit=1') as List;
        if (j.isNotEmpty) {
          final p = double.parse('${j[0][1]}');
          if (p > 0) return _minute[key] = p;
        }
      } catch (_) {}
    }
    return priceAt(s, id, t);
  }

  static double priceAt(AppState s, String id, int t) {
    if (stable.contains(id)) return 1;
    final d = s.daily[id];
    if (d == null || d.isEmpty) return s.price(id);
    if (t >= d.last[0]) return s.price(id) > 0 ? s.price(id) : d.last[1].toDouble();
    if (t <= d.first[0]) return d.first[1].toDouble();
    int lo = 0, hi = d.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (d[mid][0] <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return d[lo][1].toDouble();
  }

  // ---- balances ------------------------------------------------------------
  static BigInt _hex(String h) => BigInt.parse(h.startsWith('0x') ? (h.length == 2 ? '0' : h.substring(2)) : h, radix: 16);
  static double _div(BigInt v, int dec) => v.toDouble() / math.pow(10, dec);

  static Future<Map<String, double>> balances(String net, String addr) async {
    final out = <String, double>{};
    if (evm.containsKey(net)) {
      final toks = tokens.where((t) => t[0] == net).toList();
      final calls = <Map<String, Object>>[
        {'jsonrpc': '2.0', 'id': 0, 'method': 'eth_getBalance', 'params': [addr, 'latest']},
        for (var i = 0; i < toks.length; i++)
          {
            'jsonrpc': '2.0',
            'id': i + 1,
            'method': 'eth_call',
            'params': [
              {'to': toks[i][2], 'data': '0x70a08231${addr.substring(2).padLeft(64, '0')}'},
              'latest'
            ]
          },
      ];
      final res = await firstOk<List>(evm[net]!.rpc, (h) async => (await postJson(h, calls)) as List);
      final byId = {for (final r in res) r['id']: r};
      final n = byId[0];
      if (n == null || n['result'] == null) throw 'no answer';
      out[keyOf(net, nativeOf[net]!, addr)] = _div(_hex(n['result']), 18);
      for (var i = 0; i < toks.length; i++) {
        final r = byId[i + 1];
        final v = r?['result'];
        out[keyOf(net, toks[i][1] as String, addr)] = v is String && v.length > 2 ? _div(_hex(v), toks[i][3] as int) : 0.0;
      }
      return out;
    }
    final key = keyOf(net, nativeOf[net]!, addr);
    switch (net) {
      case 'btc':
      case 'ltc': {
        final j = await firstOk(net == 'btc' ? btcApis : ltcApis, (h) => getJson('$h/address/$addr'));
        final c = j['chain_stats'], m = j['mempool_stats'];
        out[key] = ((c['funded_txo_sum'] - c['spent_txo_sum']) + (m['funded_txo_sum'] - m['spent_txo_sum'])) / 1e8;
        return out;
      }
      case 'doge': {
        final j = await getJson('https://api.blockcypher.com/v1/doge/main/addrs/$addr/balance');
        out[key] = (j['balance'] as num) / 1e8;
        return out;
      }
      case 'sol': {
        final j = await firstOk(solRpc, (h) => postJson(h, {'jsonrpc': '2.0', 'id': 1, 'method': 'getBalance', 'params': [addr]}));
        out[key] = (j['result']['value'] as num) / 1e9;
        return out;
      }
      case 'near': {
        final j = await firstOk(nearRpc, (h) => postJson(h, {
              'jsonrpc': '2.0', 'id': 1, 'method': 'query',
              'params': {'request_type': 'view_account', 'finality': 'final', 'account_id': addr}
            }));
        out[key] = j['result'] == null ? 0.0 : BigInt.parse('${j['result']['amount']}').toDouble() / 1e24;
        return out;
      }
      case 'trx': {
        final j = await getJson('https://api.trongrid.io/v1/accounts/$addr');
        final d = (j['data'] as List).isEmpty ? null : j['data'][0];
        out[key] = d == null ? 0.0 : ((d['balance'] ?? 0) as num) / 1e6;
        for (final t in tokens.where((t) => t[0] == 'trx')) {
          double v = 0;
          for (final e in (d?['trc20'] as List? ?? [])) {
            if (e is Map && e.containsKey(t[2])) v = (double.tryParse('${e[t[2]]}') ?? 0) / math.pow(10, t[3] as int);
          }
          out[keyOf('trx', t[1] as String, addr)] = v;
        }
        return out;
      }
    }
    throw 'unsupported network';
  }

  // ---- history: every reader returns movements; FIFO then tells what is still held, when it arrived and at what price
  static Future<HistoryResult> history(AppState s, String key, double balance, {List<Wd> known = const []}) async {
    final net = netOfKey(key), id = coinOfKey(key), addr = addrOfKey(key);
    List<Mv> mv;
    if (evm.containsKey(net)) {
      mv = await _evmMoves(net, addr);
    } else if (net == 'btc' || net == 'ltc') {
      mv = await _esploraMoves(net, addr);
    } else if (net == 'sol') {
      mv = await _solMoves(addr);
    } else if (net == 'doge') {
      mv = await _dogeMoves(addr);
    } else if (net == 'trx') {
      mv = await _trxMoves(addr);
    } else if (net == 'near') {
      mv = await _nearMoves(addr);
    } else {
      throw UnsupportedError('history not available for $net');
    }
    mv.sort((a, b) => a.t.compareTo(b.t));
    try {
      await loadDaily(s, id);
    } catch (_) {}

    // withdrawals: the value is fixed at the moment the coins left
    final wds = <Wd>[];
    for (final m in mv.reversed.where((m) => m.q < 0 && !m.fee).take(150)) {
      final q = m.sent ?? -m.q;
      if (q <= 0) continue;
      final old = known.where((w) => w.t == m.t && w.h == m.h).toList();
      final price = old.isNotEmpty ? old.first.usd : await exactPrice(s, id, m.t);
      wds.add(Wd(m.t, q, price, m.h));
    }
    if (balance <= 0) return HistoryResult(<Lot>[], wds);

    // If the list does not add up to the balance (some servers skip transfers), rebuild the holding from the
    // newest incoming transfers that add up to the balance.
    // Coins that arrived through a contract (swap, bridge) are missing from the plain list: read them from the swap's receipt.
    if (evm.containsKey(net) && balance - mv.fold<double>(0.0, (a, m) => a + m.q) > balance * 0.005) {
      try {
        final hidden = await _hiddenIncoming(s, net, addr, mv, balance);
        if (hidden.isNotEmpty) {
          mv = [...mv, ...hidden];
          mv.sort((a, b) => a.t.compareTo(b.t));
        }
      } catch (_) {}
    }
    final sum = mv.fold<double>(0.0, (a, m) => a + m.q);
    if ((sum - balance).abs() > balance * 0.005) {
      var left = balance;
      final rebuilt = <Mv>[];
      for (final m in mv.reversed.where((m) => m.q > 0)) {
        if (left <= 1e-12) break;
        final take = math.min(m.q, left);
        rebuilt.add(Mv(m.t, take, m.h));
        left -= take;
      }
      if (rebuilt.isNotEmpty) {
        if (left > 1e-12) {
          final f = rebuilt.last;
          rebuilt[rebuilt.length - 1] = Mv(f.t, f.q + left, f.h);
        }
        mv = rebuilt.reversed.toList();
      }
    }

    // FIFO: what leaves uses up the oldest arrivals first
    final lots = <Lot>[];
    for (final m in mv) {
      if (m.q > 0) {
        lots.add(Lot(m.t, m.q, await exactPrice(s, id, m.t), m.h));
      } else {
        var r = -m.q;
        while (r > 1e-12 && lots.isNotEmpty) {
          final l = lots.first;
          if (l.qty <= r + 1e-12) {
            r -= l.qty;
            lots.removeAt(0);
          } else {
            l.qty -= r;
            r = 0;
          }
        }
      }
    }
    return HistoryResult(lots, wds);
  }

  static Future<List<Mv>> _esploraMoves(String net, String addr) async {
    final bases = net == 'btc' ? btcApis : ltcApis;
    final out = <Mv>[];
    String? last;
    for (var page = 0; page < 40; page++) {
      final path = last == null ? '/address/$addr/txs' : '/address/$addr/txs/chain/$last';
      final txs = await firstOk(bases, (h) => getJson('$h$path')) as List;
      final done = txs.where((tx) => tx['status']?['confirmed'] == true).toList();
      for (final tx in done) {
        var inn = 0, outv = 0;
        for (final o in tx['vout']) {
          if (o['scriptpubkey_address'] == addr) inn += (o['value'] as num).toInt();
        }
        for (final i in tx['vin']) {
          final p = i['prevout'];
          if (p != null && p['scriptpubkey_address'] == addr) outv += (p['value'] as num).toInt();
        }
        out.add(Mv((tx['status']['block_time'] as num).toInt() * 1000, (inn - outv) / 1e8, '${tx['txid']}'));
      }
      if (done.length < 25) break;
      last = '${done.last['txid']}';
    }
    return out;
  }

  // Routescan (free, no key) allows about 2 requests per second: every request goes through one slow queue and is retried when busy.
  static int _rsAt = 0;
  static Future<void> _rsQueue = Future<void>.value();
  static Future<dynamic> rsGet(String url) {
    Future<dynamic> run() async {
      for (var i = 0; i < 4; i++) {
        final wait = _rsAt + 700 - DateTime.now().millisecondsSinceEpoch;
        if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
        _rsAt = DateTime.now().millisecondsSinceEpoch;
        dynamic j;
        try {
          j = await getJson(url);
        } catch (e) {
          if (i < 3 && ('$e'.contains('429') || '$e'.toLowerCase().contains('busy'))) {
            await Future.delayed(Duration(milliseconds: 1500 * (i + 1)));
            continue;
          }
          rethrow;
        }
        final r = j is Map ? j['result'] : null;
        if (r is String && RegExp('rate limit|too many|busy', caseSensitive: false).hasMatch(r)) {
          await Future.delayed(Duration(milliseconds: 1500 * (i + 1)));
          continue;
        }
        return j;
      }
      throw 'history server busy, will retry';
    }

    final f = _rsQueue.then((_) => run());
    _rsQueue = f.then<void>((_) {}, onError: (_) {});
    return f;
  }

  static Future<List<Mv>> _evmMoves(String net, String addr) async {
    final chain = evm[net]!.chain;
    final base = 'https://api.routescan.io/v2/network/mainnet/evm/$chain/etherscan/api';
    final me = addr.toLowerCase();
    final out = <Mv>[];
    Future<List> call(String action) async {
      final j = await rsGet('$base?module=account&action=$action&address=$addr&sort=asc&page=1&offset=10000');
      final r = j['result'];
      if (r is List) {
        if (r.length >= 10000) throw 'This address has too many transactions.';
        return r;
      }
      final m = '${j['message']}'.toLowerCase();
      if (m.contains('no transactions') || m.contains('found')) return [];
      throw 'history server busy, will retry';
    }

    for (final t in await call('txlist')) {
      final ts = int.parse('${t['timeStamp']}') * 1000, h = '${t['hash']}';
      final v = '${t['isError']}' == '0' ? BigInt.parse('${t['value']}') : BigInt.zero;
      if ('${t['to']}'.toLowerCase() == me && v > BigInt.zero) out.add(Mv(ts, _div(v, 18), h));
      if ('${t['from']}'.toLowerCase() == me) {
        final fee = BigInt.parse('${t['gasUsed']}') * BigInt.parse('${t['gasPrice']}');
        out.add(Mv(ts, -_div(v + fee, 18), h, v == BigInt.zero, _div(v, 18)));
      }
    }
    try {
      for (final t in await call('txlistinternal')) {
        final v = BigInt.parse('${t['value']}'), ts = int.parse('${t['timeStamp']}') * 1000, h = '${t['hash']}';
        if ('${t['isError']}' == '1' || v == BigInt.zero) continue;
        if ('${t['to']}'.toLowerCase() == me) out.add(Mv(ts, _div(v, 18), h));
        if ('${t['from']}'.toLowerCase() == me) out.add(Mv(ts, -_div(v, 18), h, false, _div(v, 18)));
      }
    } catch (_) {}
    return out;
  }

  // Swaps (Trust Wallet / SwapKit, PancakeSwap, 1inch ...) pay out the native coin from a contract. Many free explorers do not
  // list that "internal" transfer, so the balance is higher than the plain list explains. The swap itself is visible (the token
  // that was sent out) and its receipt holds the exact amount unwrapped by the router (Withdrawal log of the wrapped coin).
  static const _wnative = {
    'eth': '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2',
    'bsc': '0xbb4cdb9cbd36b01bd1cbaebf2de08d9173bc095c',
    'pol': '0x0d500b1d8e8ef31e21c99d1db9a6444d3adf1270',
    'avax': '0xb31f66aa3c1e785363f0875a1b74e27b85fd66c7',
  };
  static const _wdTopic = '0x7fcf532c15f0a6db0bd6d0e038bea71d30d808c7d98cb3bf7268a95bf5081b65';
  static const _stableSym = {'USDT', 'USDC', 'BUSD', 'DAI', 'FDUSD', 'TUSD', 'USDC.E', 'USDT.E'};

  static Future<Map> _receipt(String net, String hash) async {
    Object? last;
    for (final host in evm[net]!.rpc) {
      try {
        final j = await postJson(host, {'jsonrpc': '2.0', 'id': 1, 'method': 'eth_getTransactionReceipt', 'params': [hash]});
        if (j['result'] is Map) return j['result'] as Map;
      } catch (e) {
        last = e;
      }
    }
    throw last ?? 'receipt not found';
  }

  static Future<List<Mv>> _hiddenIncoming(AppState s, String net, String addr, List<Mv> known, double balance) async {
    final missing = balance - known.fold<double>(0.0, (a, m) => a + m.q);
    if (missing <= 1e-12) return [];
    final me = addr.toLowerCase();
    final have = known.where((m) => m.q > 0).map((m) => m.h).toSet();
    final base = 'https://api.routescan.io/v2/network/mainnet/evm/${evm[net]!.chain}/etherscan/api';
    final j = await rsGet('$base?module=account&action=tokentx&address=$addr&sort=asc&page=1&offset=10000');
    final list = j['result'];
    if (list is! List) return [];
    final seen = <String, Map<String, Object>>{};
    for (final t in list) {
      final h = '${t['hash']}';
      if ('${t['from']}'.toLowerCase() != me || have.contains(h) || seen.containsKey(h)) continue; // the address sent a token away = a swap
      final sym = '${t['tokenSymbol']}'.toUpperCase();
      final dec = int.tryParse('${t['tokenDecimal']}') ?? 18;
      final usd = _stableSym.contains(sym) ? (double.tryParse('${t['value']}') ?? 0.0) / math.pow(10, dec) : 0.0;
      seen[h] = {'t': int.parse('${t['timeStamp']}') * 1000, 'h': h, 'usd': usd, 'w': 0.0};
    }
    final cands = seen.values.toList()..sort((a, b) => (b['t'] as int).compareTo(a['t'] as int));
    final top = cands.take(25).toList();
    if (top.isEmpty) return [];
    var sumW = 0.0;
    for (final c in top) {
      // 1) the explorer's own list of internal transfers of that very transaction
      try {
        final ij = await rsGet('$base?module=account&action=txlistinternal&txhash=${c['h']}');
        final ir = ij['result'];
        if (ir is List) {
          for (final t in ir) {
            if ('${t['isError']}' != '1' && '${t['to']}'.toLowerCase() == me) {
              c['w'] = (c['w'] as double) + _div(BigInt.parse('${t['value']}'), 18);
            }
          }
        }
      } catch (_) {}
      if ((c['w'] as double) > 0) {
        sumW += c['w'] as double;
        continue;
      }
      // 2) the receipt: the router unwraps the wrapped coin and forwards it
      try {
        final rec = await _receipt(net, c['h'] as String);
        for (final l in (rec['logs'] as List)) {
          final topics = l['topics'] as List;
          if ('${l['address']}'.toLowerCase() == _wnative[net] && topics.isNotEmpty && '${topics[0]}' == _wdTopic) {
            final data = '${l['data']}';
            c['w'] = (c['w'] as double) + _div(BigInt.parse(data.substring(2), radix: 16), 18);
          }
        }
      } catch (_) {}
      sumW += c['w'] as double;
    }
    final out = <Mv>[];
    if (sumW > 0 && sumW >= missing * 0.995) {
      // exact amounts from the receipts, newest swaps first, until they add up to the balance
      var left = missing;
      for (final c in top.where((c) => (c['w'] as double) > 0)) {
        if (left <= 1e-12) break;
        final take = math.min(c['w'] as double, left);
        out.add(Mv(c['t'] as int, take, c['h'] as String));
        left -= take;
      }
      if (left > 1e-12 && out.isNotEmpty) {
        final f = out[0];
        out[0] = Mv(f.t, f.q + left, f.h);
      }
      return out;
    }
    // no readable receipt: split what is missing between the stable-coin swaps by the price at that minute
    final id = nativeOf[net]!;
    final parts = <Map<String, Object>>[];
    var total = 0.0;
    for (final c in top.where((c) => (c['usd'] as double) > 0)) {
      final p = await exactPrice(s, id, c['t'] as int);
      if (p > 0) {
        final e = (c['usd'] as double) / p;
        parts.add({'t': c['t'] as int, 'h': c['h'] as String, 'e': e});
        total += e;
      }
    }
    if (parts.isEmpty || total <= 0) return [];
    for (final p in parts) {
      out.add(Mv(p['t'] as int, missing * ((p['e'] as double) / total), p['h'] as String));
    }
    return out;
  }

  /// Manual BNB entries -> lots. Coins that were spent leave from the oldest entry first; the price is the Binance price of that minute.
  static Future<List<Lot>> manualLots(AppState s, String id, List<ManualLot> list, double balance) async {
    try {
      await loadDaily(s, id);
    } catch (_) {}
    final sorted = [...list]..sort((a, b) => a.t.compareTo(b.t));
    var over = sorted.fold<double>(0.0, (a, m) => a + double.parse(m.qty)) - balance;
    final lots = <Lot>[];
    for (final m in sorted) {
      var q = double.parse(m.qty);
      if (over > 1e-12) {
        final cut = math.min(over, q);
        q -= cut;
        over -= cut;
      }
      if (q <= 1e-12) continue;
      lots.add(Lot(m.t, q, await exactPrice(s, id, m.t), m.h));
    }
    return lots;
  }

  /// The time of a BNB transaction, read from its hash (receipt -> block -> timestamp).
  static Future<int> timeFromHash(String hash) async {
    final rec = await _receipt('bsc', hash);
    for (final host in evm['bsc']!.rpc) {
      try {
        final j = await postJson(host, {'jsonrpc': '2.0', 'id': 1, 'method': 'eth_getBlockByNumber', 'params': [rec['blockNumber'], false]});
        final ts = j['result']?['timestamp'];
        if (ts != null) return int.parse('$ts'.substring(2), radix: 16) * 1000;
      } catch (_) {}
    }
    throw 'time not found';
  }

  static Future<List<Mv>> _solMoves(String addr) async {
    final j = await firstOk(solRpc, (h) => postJson(h, {'jsonrpc': '2.0', 'id': 1, 'method': 'getSignaturesForAddress', 'params': [addr, {'limit': 101}]}));
    final list = j['result'] as List;
    if (list.length > 100) throw 'Too many Solana transactions to read the history.';
    final out = <Mv>[];
    for (final item in list) {
      final r = await firstOk(solRpc, (h) => postJson(h, {
            'jsonrpc': '2.0', 'id': 1, 'method': 'getTransaction',
            'params': [item['signature'], {'encoding': 'jsonParsed', 'maxSupportedTransactionVersion': 0}]
          }));
      final t = r['result'];
      if (t == null) throw 'Part of the Solana history is not available.';
      final keys = t['transaction']['message']['accountKeys'] as List;
      final i = keys.indexWhere((k) => (k is Map ? k['pubkey'] : k) == addr);
      if (i < 0) continue;
      final post = (t['meta']['postBalances'] as List)[i] as num, pre = (t['meta']['preBalances'] as List)[i] as num;
      final delta = post - pre, feeLamports = (t['meta']['fee'] as num?) ?? 0;
      out.add(Mv((t['blockTime'] as num).toInt() * 1000, delta / 1e9, '${item['signature']}', delta < 0 && -delta <= feeLamports));
    }
    return out;
  }

  static Future<List<Mv>> _dogeMoves(String addr) async {
    final j = await getJson('https://api.blockcypher.com/v1/doge/main/addrs/$addr/full?limit=50');
    if (j['hasMore'] == true) throw 'This address has too many transactions.';
    final out = <Mv>[];
    for (final t in (j['txs'] as List? ?? [])) {
      if (t['confirmed'] == null) continue;
      var inn = 0, outv = 0;
      for (final o in (t['outputs'] as List)) {
        if ((o['addresses'] as List?)?.contains(addr) == true) inn += (o['value'] as num).toInt();
      }
      for (final i in (t['inputs'] as List)) {
        if ((i['addresses'] as List?)?.contains(addr) == true) outv += (i['output_value'] as num).toInt();
      }
      out.add(Mv(DateTime.parse('${t['confirmed']}').millisecondsSinceEpoch, (inn - outv) / 1e8, '${t['hash']}'));
    }
    return out;
  }

  static Future<List<Mv>> _trxMoves(String addr) async {
    final raw = b58decode(addr);
    if (raw == null || raw.length < 21) throw 'Tron address could not be read.';
    final me = raw.take(21).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final j = await getJson('https://api.trongrid.io/v1/accounts/$addr/transactions?only_confirmed=true&limit=200');
    if (j['data'] is! List || (j['meta'] is Map && j['meta']['fingerprint'] != null)) throw 'Tron history is not complete.';
    final out = <Mv>[];
    for (final t in (j['data'] as List)) {
      final contracts = t['raw_data']?['contract'] as List?;
      final ret = t['ret'] as List?;
      if (contracts == null || contracts.isEmpty || ret == null || ret.isEmpty) continue;
      final c = contracts.first;
      if (c['type'] != 'TransferContract' || ret.first['contractRet'] != 'SUCCESS') continue;
      final v = c['parameter']['value'];
      final amount = (v['amount'] as num).toInt();
      var units = 0;
      double? sent;
      if ('${v['to_address']}' == me) units += amount;
      if ('${v['owner_address']}' == me) {
        units -= amount + ((ret.first['fee'] ?? 0) as num).toInt();
        sent = amount / 1e6;
      }
      out.add(Mv((t['block_timestamp'] as num).toInt(), units / 1e6, '${t['txID']}', false, sent));
    }
    return out;
  }

  static Future<List<Mv>> _nearMoves(String addr) async {
    final j = await postJson('https://tx.main.fastnear.com/v0/account', {'account_id': addr, 'desc': false, 'limit': 101});
    final txs = j['account_txs'];
    if (txs is! List) throw 'NEAR history is not available.';
    if (txs.length > 100 || j['resume_token'] != null) throw 'NEAR history: too many transactions.';
    final out = <Mv>[];
    var prev = BigInt.zero;
    for (final t in txs) {
      final r = await postJson('https://archival-rpc.mainnet.fastnear.com', {
        'jsonrpc': '2.0', 'id': 1, 'method': 'query',
        'params': {'request_type': 'view_account', 'block_id': (t['tx_block_height'] as num).toInt() + 5, 'account_id': addr}
      });
      final res = r['result'];
      if (res == null || res['amount'] == null) {
        if (prev == BigInt.zero) continue; // the account did not exist yet
        throw 'NEAR history: part of it is not available.';
      }
      final now = BigInt.parse('${res['amount']}');
      final ms = (BigInt.parse('${t['tx_block_timestamp']}') ~/ BigInt.from(1000000)).toInt();
      out.add(Mv(ms, _div(now - prev, 24), '${t['transaction_hash']}'));
      prev = now;
    }
    return out;
  }
}

// ============================================================================
// 5. Formatting helpers
// ============================================================================
const violet = Color(0xff7c5cff), green = Color(0xff2ecc8f), red = Color(0xffff5a6e);

String group(double v, int dec, bool indian) {
  final neg = v < 0;
  final s = v.abs().toStringAsFixed(dec);
  final parts = s.split('.');
  var i = parts[0];
  String g;
  if (indian && i.length > 3) {
    final tail = i.substring(i.length - 3);
    var head = i.substring(0, i.length - 3);
    final b = StringBuffer();
    while (head.length > 2) {
      b.write('${head.substring(head.length - 2)},');
      head = head.substring(0, head.length - 2);
    }
    final rev = b.toString().split(',').where((e) => e.isNotEmpty).toList().reversed.join(',');
    g = '${head.isEmpty ? '' : '$head,'}${rev.isEmpty ? '' : '$rev,'}$tail';
  } else {
    g = i.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  }
  return '${neg ? '-' : ''}$g${dec > 0 ? '.${parts[1]}' : ''}';
}

String money(AppState s, double usd, {bool sign = false, int? dec}) {
  if (s.hide) return '••••';
  final v = usd * s.rate;
  final d = dec ?? (v.abs() < 1 && v != 0 ? 4 : 2);
  final body = group(v.abs(), d, s.cur == 'inr');
  final sym = currencies[s.cur]!;
  final sg = v < 0 ? '-' : (sign && v > 0 ? '+' : '');
  return '$sg$sym$body';
}

String qtyStr(double q) {
  if (q >= 1000) return group(q, 2, false);
  if (q >= 1) return q.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
  return q.toStringAsFixed(8).replaceFirst(RegExp(r'\.?0+$'), '');
}

String pctStr(double p) => '${p >= 0 ? '▲' : '▼'} ${p.abs().toStringAsFixed(2)}%';
Color tone(double v) => v >= 0 ? green : red;

String dateTimeStr(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dateStr(ms)} ${two(d.hour)}:${two(d.minute)}';
}

String hashShort(String h) => h.length > 12 ? '${h.substring(0, 6)}…${h.substring(h.length - 4)}' : h;

String dateStr(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${m[d.month - 1]} ${d.day}, ${d.year}';
}

// ============================================================================
// 6. App, theme
// ============================================================================
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const AsulApp());
}

class AsulApp extends StatefulWidget {
  const AsulApp({super.key});
  @override
  State<AsulApp> createState() => _AsulAppState();
}

class _AsulAppState extends State<AsulApp> {
  final s = AppState();
  bool ready = false;
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    s.init().then((_) => setState(() => ready = true));
    // Auto theme follows the clock: light from 06:00 to 18:00, dark at night.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (s.theme == 'auto' && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  ThemeMode _mode() {
    if (s.theme == 'light') return ThemeMode.light;
    if (s.theme == 'dark') return ThemeMode.dark;
    final h = DateTime.now().hour;
    return h >= 6 && h < 18 ? ThemeMode.light : ThemeMode.dark;
  }

  ThemeData _theme(Brightness b) {
    final dark = b == Brightness.dark;
    final bg = dark ? const Color(0xff07060c) : const Color(0xfff6f5fb);
    return ThemeData(
      brightness: b,
      useMaterial3: true,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.fromSeed(seedColor: violet, brightness: b, surface: dark ? const Color(0xff121019) : Colors.white),
      cardColor: dark ? const Color(0xff121019) : Colors.white,
      dividerColor: dark ? const Color(0xff241f33) : const Color(0xffe6e2f2),
      appBarTheme: AppBarTheme(backgroundColor: bg, elevation: 0, scrolledUnderElevation: 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => MaterialApp(
        title: 'AŞŪL Crypto Tracker',
        debugShowCheckedModeBanner: false,
        themeMode: _mode(),
        themeAnimationDuration: const Duration(milliseconds: 500),
        themeAnimationCurve: Curves.easeInOut,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: ready ? Home(s: s) : const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
    );
  }
}

// ============================================================================
// 7. Home screen
// ============================================================================
class Home extends StatefulWidget {
  final AppState s;
  const Home({super.key, required this.s});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  AppState get s => widget.s;
  final scroll = ScrollController();
  final page = PageController();
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final top = MediaQuery.of(context).padding.top;
        return Scaffold(
          extendBody: false,
          body: RefreshIndicator(
            onRefresh: s.refresh,
            edgeOffset: top + 56,
            child: CustomScrollView(
              controller: scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                _header(top),
                SliverToBoxAdapter(child: _chartCard()),
                SliverToBoxAdapter(child: _ranges()),
                SliverToBoxAdapter(child: _tabs()),
                SliverToBoxAdapter(child: _listArea()),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
          bottomNavigationBar: Dock(s: s, scroll: scroll),
        );
      },
    );
  }

  Widget _header(double top) {
    final total = s.total, cost = s.cost, gain = s.valueKnown - cost;
    final pct = cost > 0 ? gain / cost * 100 : 0.0;
    final day = s.assets.fold(0.0, (a, r) => a + r.value - r.value / (1 + r.chg / 100));
    final dayPct = total > 0 ? day / (total - day) * 100 : 0.0;
    final shownGain = s.range == '24H' ? day : gain;
    final shownPct = s.range == '24H' ? dayPct : pct;
    final w = s.wallets.where((e) => e.id == s.selected).toList();
    return SliverAppBar(
      pinned: true,
      automaticallyImplyLeading: false,
      expandedHeight: 190,
      toolbarHeight: 56,
      flexibleSpace: LayoutBuilder(builder: (context, box) {
        final minH = 56 + top, maxH = 190 + top;
        final t = ((box.maxHeight - minH) / (maxH - minH)).clamp(0.0, 1.0);
        return Stack(children: [
          Positioned(
            left: 16, right: 16, top: top + 8,
            child: Row(children: [
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => showSettings(context, s),
                child: Padding(padding: const EdgeInsets.all(6), child: Text(s.cur.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w700))),
              ),
              const Spacer(),
              if (s.busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              InkWell(
                onTap: () => showWallets(context, s),
                borderRadius: BorderRadius.circular(20),
                child: CircleAvatar(radius: 17, backgroundColor: violet, child: const Icon(Icons.person, size: 20, color: Colors.white)),
              ),
            ]),
          ),
          Positioned(
            left: 0, right: 0, top: top + 4 + (1 - t) * 4 + t * 46,
            child: GestureDetector(
              onTap: () => s.set(() => s.hide = !s.hide),
              child: Column(children: [
                Text(money(s, total), style: TextStyle(fontSize: 22 + 12 * t, fontWeight: FontWeight.w700, letterSpacing: -.5)),
                if (t > .35)
                  Opacity(
                    opacity: t,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(money(s, shownGain, sign: true), style: TextStyle(color: tone(shownGain), fontWeight: FontWeight.w600)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: tone(shownGain).withOpacity(.14), borderRadius: BorderRadius.circular(10)),
                          child: Text(pctStr(shownPct), style: TextStyle(color: tone(shownGain), fontWeight: FontWeight.w700, fontSize: 13)),
                        ),
                      ]),
                    ),
                  ),
                if (t > .6 && w.isNotEmpty) Opacity(opacity: t, child: Padding(padding: const EdgeInsets.only(top: 6), child: Text(w.first.name, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)))),
              ]),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _chartCard() {
    final pts = s.series();
    if (pts.length < 2) {
      return SizedBox(height: 170, child: Center(child: Text(s.wallets.isEmpty ? 'Tap + to add an address' : 'Reading your history…', style: TextStyle(color: Theme.of(context).hintColor))));
    }
    final spots = [for (var i = 0; i < pts.length; i++) FlSpot(i.toDouble(), pts[i].value * s.rate)];
    final lo = spots.map((e) => e.y).reduce(math.min), hi = spots.map((e) => e.y).reduce(math.max);
    final up = pts.last.value >= pts.first.value;
    final c = up ? green : red;
    return SizedBox(
      height: 190,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: LineChart(LineChartData(
          minY: lo - (hi - lo) * .1 - 0.0001, maxY: hi + (hi - lo) * .1 + 0.0001,
          gridData: const FlGridData(show: false),
          titlesData: const FlTitlesData(show: false),
          borderData: FlBorderData(show: false),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (list) => list.map((e) {
                final p = pts[e.spotIndex];
                return LineTooltipItem('${dateStr(p.t)}\n${s.hide ? '••••' : money(s, p.value)}', const TextStyle(fontWeight: FontWeight.w600, fontSize: 12));
              }).toList(),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots, isCurved: true, curveSmoothness: .2, barWidth: 2.6, color: c, dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(show: true, gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.withOpacity(.28), c.withOpacity(0)])),
            ),
          ],
        )),
      ),
    );
  }

  Widget _ranges() {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          for (final r in ranges)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: ChoiceChip(
                label: Text(r),
                selected: s.range == r,
                showCheckmark: false,
                onSelected: (_) async {
                  s.set(() => s.range = r);
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: ActionChip(avatar: const Icon(Icons.bar_chart, size: 18), label: const Text('Yearly'), onPressed: () => openAnalytics(context, s)),
          ),
        ],
      ),
    );
  }

  Widget _tabs() {
    Widget t(String n, int i) => Expanded(
          child: InkWell(
            onTap: () => setState(() => tab = i),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: tab == i ? violet : Theme.of(context).dividerColor, width: 2.5))),
              child: Center(child: Text(n, style: TextStyle(fontWeight: FontWeight.w700, color: tab == i ? violet : Theme.of(context).hintColor))),
            ),
          ),
        );
    return Row(children: [t('ASSETS', 0), t('HISTORY', 1)]);
  }

  Widget _listArea() {
    return GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -200 && tab == 0) setState(() => tab = 1);
        if (v > 200 && tab == 1) setState(() => tab = 0);
      },
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: KeyedSubtree(key: ValueKey(tab), child: tab == 0 ? _assets() : _history()),
      ),
    );
  }

  Widget _assets() {
    final list = s.assets;
    return Column(children: [
      if (s.problem.isNotEmpty)
        Container(
          margin: const EdgeInsets.all(12), padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.orange.withOpacity(.12), borderRadius: BorderRadius.circular(14)),
          child: Text(s.problem, style: const TextStyle(fontSize: 12.5)),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Row(children: [
          Text('Qty. Total', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          const Spacer(),
          GestureDetector(
            onTap: () => s.set(() => s.sinceBought = !s.sinceBought),
            child: Text(s.sinceBought ? 'Since bought ⇄' : '24h P/L ⇄', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ),
          const Spacer(),
          Text('Price', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
        ]),
      ),
      if (list.isEmpty)
        Padding(padding: const EdgeInsets.all(40), child: Text(s.wallets.isEmpty ? 'No address yet. Tap + below.' : 'Nothing held on this wallet.', style: TextStyle(color: Theme.of(context).hintColor))),
      for (final a in list) _assetRow(a),
    ]);
  }

  Widget _assetRow(AssetRow a) {
    final c = coins[a.id]!;
    final dayAmt = a.value - a.value / (1 + a.chg / 100);
    final amt = s.sinceBought && a.known ? a.gain : dayAmt;
    final pc = s.sinceBought && a.known ? a.pct : a.chg;
    return InkWell(
      onTap: () => showCoinSheet(context, s, a),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(children: [
          CoinDot(c),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${c.sym} ${s.hide ? '••' : qtyStr(a.qty)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(money(s, a.value), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
            ]),
          ),
          Expanded(
            flex: 5,
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(money(s, amt, sign: true), style: TextStyle(color: tone(amt), fontWeight: FontWeight.w600, fontSize: 13)),
              Container(
                margin: const EdgeInsets.only(top: 3), padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: tone(pc).withOpacity(.14), borderRadius: BorderRadius.circular(8)),
                child: Text(pctStr(pc), style: TextStyle(color: tone(pc), fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
          Expanded(flex: 4, child: Text(money(s, s.price(a.id)), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
        ]),
      ),
    );
  }

  Widget _history() {
    final rows = <MapEntry<String, Lot>>[];
    for (final k in s.keys) {
      for (final l in s.holds[k]!.lots ?? <Lot>[]) {
        rows.add(MapEntry(k, l));
      }
    }
    rows.sort((a, b) => b.value.t.compareTo(a.value.t));
    if (rows.isEmpty) {
      return Padding(padding: const EdgeInsets.all(40), child: Text('No buy history yet.\n(Native coins of Bitcoin, Litecoin, Ethereum, BNB Chain, Polygon, Avalanche, Solana, NEAR, Tron and Dogecoin are read automatically.)', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)));
    }
    return Column(children: [
      for (final e in rows)
        ListTile(
          leading: CoinDot(coins[coinOfKey(e.key)]!),
          title: Text('${coins[coinOfKey(e.key)]!.sym}  ${s.hide ? '••' : qtyStr(e.value.qty)}', style: const TextStyle(fontWeight: FontWeight.w600)),
          isThreeLine: e.value.h.isNotEmpty,
          onTap: e.value.h.isEmpty ? null : () => _copyHash(context, e.value.h),
          subtitle: Text('Received  ·  ${dateTimeStr(e.value.t)}\n${netNames[netOfKey(e.key)]}${e.value.h.isEmpty ? '' : '  ·  ${hashShort(e.value.h)}'}'),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(s, e.value.qty * e.value.usd)),
            Text('@ ${money(s, e.value.usd)}', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ]),
        ),
    ]);
  }
}

void _copyHash(BuildContext context, String h) {
  Clipboard.setData(ClipboardData(text: h));
  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Transaction hash copied'), duration: Duration(seconds: 1)));
}

class CoinDot extends StatelessWidget {
  final Coin c;
  final double size;
  const CoinDot(this.c, {super.key, this.size = 40});
  @override
  Widget build(BuildContext context) => Container(
        width: size, height: size,
        decoration: BoxDecoration(color: c.color, shape: BoxShape.circle),
        child: Center(child: Text(c.sym.substring(0, math.min(c.sym.length, 3)), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * .3))),
      );
}

// ============================================================================
// 8. Fixed bottom dock (the + button can never scroll away)
// ============================================================================
class Dock extends StatelessWidget {
  final AppState s;
  final ScrollController scroll;
  const Dock({super.key, required this.s, required this.scroll});

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    Widget item(IconData i, String t, VoidCallback f) => Expanded(
          child: InkWell(
            onTap: f,
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(i, color: hint, size: 24), const SizedBox(height: 2), Text(t, style: TextStyle(color: hint, fontSize: 11, fontWeight: FontWeight.w600))])),
          ),
        );
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 72,
          child: Row(children: [
            item(Icons.home_outlined, 'Portfolio', () => scroll.animateTo(0, duration: const Duration(milliseconds: 350), curve: Curves.easeOut)),
            item(Icons.pie_chart_outline, 'Analytics', () => openAnalytics(context, s)),
            Expanded(
              child: Center(
                child: Transform.translate(
                  offset: const Offset(0, -8),
                  child: SizedBox(
                    width: 56, height: 56,
                    child: FloatingActionButton(
                      heroTag: 'add', backgroundColor: violet, elevation: 6, shape: const CircleBorder(),
                      onPressed: () => showAdd(context, s),
                      child: const Icon(Icons.add, color: Colors.white, size: 30),
                    ),
                  ),
                ),
              ),
            ),
            item(s.theme == 'light' ? Icons.wb_sunny_outlined : s.theme == 'dark' ? Icons.nightlight_round : Icons.schedule, 'Theme', () => s.set(() => s.theme = s.theme == 'auto' ? 'light' : s.theme == 'light' ? 'dark' : 'auto')),
            item(Icons.tune, 'Settings', () => showSettings(context, s)),
          ]),
        ),
      ),
    );
  }
}

// ============================================================================
// 9. Sheets: add address, wallets, settings, coin detail
// ============================================================================
Future<void> _sheet(BuildContext c, Widget Function(BuildContext) b) => showModalBottomSheet(
      context: c, isScrollControlled: true, showDragHandle: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom), child: b(ctx)),
    );

void showAdd(BuildContext context, AppState s) {
  final ctl = TextEditingController();
  final chains = <String>{};
  var msg = '', busy = false, newWallet = s.wallets.isEmpty;
  _sheet(context, (ctx) => StatefulBuilder(builder: (ctx, set) {
        final a = normAddr(ctl.text), kind = kindOf(a);
        Future<void> go() async {
          if (kind == null) {
            set(() => msg = 'This address is not recognised. Supported: Bitcoin, Ethereum and other 0x networks, Solana, NEAR, Litecoin, Dogecoin, Tron.');
            return;
          }
          final picks = kind == 'evm' && chains.isNotEmpty && chains.length < evm.length ? chains.toList() : <String>[];
          final roots = picks.isEmpty ? [a] : picks.map((n) => '$a#$n').toList();
          for (final r in roots) {
            for (final w in s.wallets) {
              if (w.roots.any((x) => x == r || (baseOf(x) == baseOf(r) && (!x.contains('#') || !r.contains('#'))))) {
                set(() => msg = 'This address is already in "${w.name}" for the network you chose.');
                return;
              }
            }
          }
          set(() { busy = true; msg = ''; });
          try {
            final nets = roots.expand(netsOf).toSet().toList();
            final res = await Future.wait(nets.map((n) => Net.balances(n, a).then<Object?>((v) => v, onError: (e) => e)));
            if (res.every((e) => e is! Map)) throw res.first!;
            final target = newWallet ? null : (s.selected != 'all' ? s.selected : s.wallets.first.id);
            s.addRoots(roots, target);
            if (ctx.mounted) Navigator.pop(ctx);
            s.refresh();
          } catch (e) {
            set(() { busy = false; msg = 'Could not read this address: $e'; });
          }
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Add address', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Paste a public address only. Never a seed phrase or private key.', style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 13)),
            const SizedBox(height: 14),
            TextField(
              controller: ctl, autocorrect: false, enableSuggestions: false, onChanged: (_) => set(() => msg = ''),
              decoration: InputDecoration(
                hintText: 'bc1…  0x…  T…  name.near  Solana…', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                suffixIcon: IconButton(icon: const Icon(Icons.paste), onPressed: () async {
                  final d = await Clipboard.getData('text/plain');
                  if (d?.text != null) { ctl.text = d!.text!.trim(); set(() {}); }
                }),
              ),
            ),
            if (kind != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Detected: ${kind == 'evm' ? 'EVM address (Ethereum, BNB Chain, Polygon, Avalanche)' : netNames[kind]}', style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 13))),
            if (kind == 'evm') ...[
              const SizedBox(height: 10),
              const Text('Which network is this address on?', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                for (final n in evm.keys) FilterChip(label: Text(netNames[n]!), selected: chains.contains(n), onSelected: (v) => set(() => v ? chains.add(n) : chains.remove(n))),
                FilterChip(label: const Text('All networks'), selected: chains.isEmpty, onSelected: (_) => set(chains.clear)),
              ]),
            ],
            if (s.wallets.isNotEmpty)
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Add to a new wallet'), value: newWallet, onChanged: (v) => set(() => newWallet = v)),
            if (msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(msg, style: const TextStyle(color: red, fontSize: 13))),
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: FilledButton(style: FilledButton.styleFrom(backgroundColor: violet, padding: const EdgeInsets.all(16)), onPressed: busy ? null : go, child: Text(busy ? 'Scanning…' : 'Scan'))),
            if (s.bscKeys.isNotEmpty)
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    showManualBnb(context, s);
                  },
                  child: const Text('Add BNB history by hand'),
                ),
              ),
          ]),
        );
      }));
}

/// Add BNB history by hand. Only BNB: everything else is tracked automatically.
void showManualBnb(BuildContext context, AppState s) {
  final hash = TextEditingController(), qty = TextEditingController(), when = TextEditingController();
  var msg = '', busy = false, armed = '';
  String? key = s.bscKeys.isEmpty ? null : s.bscKeys.first;
  _sheet(context, (ctx) => StatefulBuilder(builder: (ctx, set) {
        final hint = Theme.of(ctx).hintColor;
        final hold = key == null ? null : s.holds[key!];
        final entries = <ManualLot>[...(hold?.manual ?? [])]..sort((a, b) => b.t.compareTo(a.t));

        Future<void> refreshLots() async {
          if (hold == null || key == null) return;
          final l = await Net.manualLots(s, coinOfKey(key!), hold.manual, hold.qty);
          hold.lots = l.isEmpty ? null : l;
          hold.err = null;
          s.set(() {});
        }

        Future<void> add() async {
          if (hold == null || key == null) return;
          final q = qty.text.trim().replaceAll(',', '.');
          if (!RegExp(r'^\d+(\.\d{1,18})?$').hasMatch(q) || double.parse(q) <= 0) {
            set(() => msg = 'Type the quantity exactly as your wallet shows it (up to 18 decimals).');
            return;
          }
          final t = DateTime.tryParse(when.text.trim().replaceFirst(' ', 'T'));
          if (t == null) {
            set(() => msg = 'Type the date and time like 2026-12-11 22:45:00 (your phone time).');
            return;
          }
          if (t.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
            set(() => msg = 'That date is in the future.');
            return;
          }
          final used = hold.manual.fold<double>(0.0, (a, m) => a + double.parse(m.qty));
          if (used + double.parse(q) > hold.qty + 1e-10) {
            set(() => msg = 'Too much: this address holds ${qtyStr(hold.qty)} BNB and ${qtyStr(used)} BNB is already added.');
            return;
          }
          set(() { busy = true; msg = ''; });
          hold.manual.add(ManualLot(t.millisecondsSinceEpoch, q, hash.text.trim()));
          try {
            await refreshLots();
            hash.clear();
            qty.clear();
            when.clear();
          } catch (e) {
            hold.manual.removeLast();
            msg = 'Could not add this entry: $e';
          }
          set(() => busy = false);
        }

        Future<void> fillTime(String h) async {
          if (!RegExp(r'^0x[0-9a-fA-F]{64}$').hasMatch(h.trim()) || when.text.isNotEmpty) return;
          try {
            final ms = await Net.timeFromHash(h.trim());
            if (when.text.isEmpty) {
              final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
              String two(int n) => n.toString().padLeft(2, '0');
              when.text = '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
              set(() {});
            }
          } catch (_) {}
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Add BNB history', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text("For BNB that arrived through a swap. Copy the details from your wallet's transaction page.", style: TextStyle(color: hint, fontSize: 13)),
            const SizedBox(height: 14),
            if (s.bscKeys.length > 1)
              DropdownButtonFormField<String>(
                value: key,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'BNB address', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
                items: [for (final k in s.bscKeys) DropdownMenuItem(value: k, child: Text('${hashShort(addrOfKey(k))} · ${qtyStr(s.holds[k]!.qty)} BNB', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => set(() => key = v),
              ),
            if (s.bscKeys.length > 1) const SizedBox(height: 12),
            TextField(
              controller: hash, autocorrect: false, enableSuggestions: false, onChanged: fillTime,
              decoration: InputDecoration(labelText: 'Transaction hash', hintText: '0x…', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: qty,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: InputDecoration(labelText: 'Quantity received (every digit)', hintText: '0.0157891091011', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: when, keyboardType: TextInputType.datetime,
              decoration: InputDecoration(labelText: 'Date and time', hintText: '2026-12-11 22:45:00', border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
            ),
            if (msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(msg, style: const TextStyle(color: red, fontSize: 13))),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: FilledButton(style: FilledButton.styleFrom(backgroundColor: violet, padding: const EdgeInsets.all(16)), onPressed: busy ? null : add, child: Text(busy ? 'Adding…' : 'Add'))),
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Added by hand', style: TextStyle(color: hint, fontSize: 13)),
              for (final m in entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${m.qty} BNB', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${dateTimeStr(m.t)}${m.h.isEmpty ? '' : '\n${hashShort(m.h)}'}'),
                  trailing: TextButton(
                    onPressed: () async {
                      final id = '${m.t}|${m.h}';
                      if (armed != id) {
                        set(() => armed = id);
                        return;
                      }
                      armed = '';
                      hold!.manual.remove(m);
                      await refreshLots();
                      set(() {});
                    },
                    child: Text(armed == '${m.t}|${m.h}' ? 'Tap again to remove' : 'Remove', style: const TextStyle(color: red, fontSize: 12)),
                  ),
                ),
            ],
          ]),
        );
      }));
}

void showWallets(BuildContext context, AppState s) {
  String armed = '';
  _sheet(context, (ctx) => StatefulBuilder(builder: (ctx, set) {
        Widget tile(String id, String name, String sub, {List<String> roots = const []}) => Column(children: [
              ListTile(
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(sub),
                trailing: s.selected == id ? const Icon(Icons.check_circle, color: violet) : null,
                onTap: () { s.set(() => s.selected = id); Navigator.pop(ctx); },
              ),
              for (final r in roots)
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 8),
                  child: Row(children: [
                    Expanded(child: Text('${selOf(r).isEmpty ? '' : '${netNames[selOf(r)]}: '}${baseOf(r)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 12))),
                    TextButton(
                      onPressed: () { if (armed == r) { s.removeRoot(r); armed = ''; } else { armed = r; } set(() {}); },
                      child: Text(armed == r ? 'Tap again to remove' : 'Remove', style: const TextStyle(color: red, fontSize: 12)),
                    ),
                  ]),
                ),
              if (id != 'all')
                Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () { if (armed == id) { s.removeWallet(id); Navigator.pop(ctx); } else { armed = id; set(() {}); } }, child: Text(armed == id ? 'Tap again to remove the wallet' : 'Remove wallet', style: const TextStyle(color: red, fontSize: 12)))),
            ]);
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(children: [
            const Text('Wallets', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            tile('all', 'All wallets', '${s.wallets.length} wallets'),
            for (final w in s.wallets) tile(w.id, w.name, '${w.roots.length} addresses', roots: w.roots),
          ]),
        );
      }));
}

void showSettings(BuildContext context, AppState s) {
  _sheet(context, (ctx) => ListenableBuilder(
        listenable: s,
        builder: (ctx, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Settings', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            const Text('Currency', style: TextStyle(fontWeight: FontWeight.w600)),
            Wrap(spacing: 8, children: [for (final c in currencies.keys) ChoiceChip(label: Text(c.toUpperCase()), selected: s.cur == c, onSelected: (_) => s.set(() => s.cur = c))]),
            const SizedBox(height: 16),
            const Text('Theme', style: TextStyle(fontWeight: FontWeight.w600)),
            Wrap(spacing: 8, children: [
              for (final t in ['auto', 'light', 'dark'])
                ChoiceChip(
                  label: Icon(t == 'light' ? Icons.wb_sunny_outlined : t == 'dark' ? Icons.nightlight_round : Icons.schedule, size: 20),
                  selected: s.theme == t,
                  showCheckmark: false,
                  onSelected: (_) => s.set(() => s.theme = t),
                ),
            ]),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Hide amounts'), value: s.hide, onChanged: (v) => s.set(() => s.hide = v)),
            const SizedBox(height: 8),
            Text('Prices: Binance live market data (CoinGecko for the rest). Exchange rates: open.er-api.com. Your addresses stay on this phone.\nDeveloper: SAFWAN', style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 12)),
          ]),
        ),
      ));
}

void showCoinSheet(BuildContext context, AppState s, AssetRow a) {
  final c = coins[a.id]!;
  Widget line(String k, String v, {Color? col}) => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [Text(k, style: TextStyle(color: Theme.of(context).hintColor)), const Spacer(), Text(v, style: TextStyle(fontWeight: FontWeight.w600, color: col))]));
  _sheet(context, (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CoinDot(c, size: 56), const SizedBox(height: 8),
          Text(c.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text(money(s, a.value), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
          Text('${s.hide ? '••' : qtyStr(a.qty)} ${c.sym}', style: TextStyle(color: Theme.of(ctx).hintColor)),
          const SizedBox(height: 12),
          line('Price now', money(s, s.price(a.id))),
          line('24h', pctStr(a.chg), col: tone(a.chg)),
          line('Invested', a.known ? money(s, a.cost) : '—'),
          line('Profit / loss', a.known ? '${money(s, a.gain, sign: true)}  ${pctStr(a.pct)}' : 'history not available', col: a.known ? tone(a.gain) : null),
        ]),
      ));
}

// ============================================================================
// 10. Analytics: Allocation | Coins (swipe between pages)
// ============================================================================
void openAnalytics(BuildContext context, AppState s) {
  Navigator.of(context).push(PageRouteBuilder(
    pageBuilder: (_, __, ___) => AnalyticsPage(s: s),
    transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child)),
  ));
}

class AnalyticsPage extends StatelessWidget {
  final AppState s;
  const AnalyticsPage({super.key, required this.s});
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Analytics'),
          bottom: const TabBar(indicatorColor: violet, labelColor: violet, tabs: [Tab(text: 'Allocation'), Tab(text: 'Coins'), Tab(text: 'Withdrawals')]),
        ),
        body: ListenableBuilder(listenable: s, builder: (context, _) => TabBarView(children: [_alloc(context), _CoinsTab(s: s), _WdTab(s: s)])),
      ),
    );
  }

  Widget _alloc(BuildContext context) {
    final list = s.assets.where((a) => a.value > 0).toList();
    final total = s.total;
    if (list.isEmpty) return const Center(child: Text('Nothing to show yet'));
    return ListView(padding: const EdgeInsets.all(20), children: [
      SizedBox(
        height: 220,
        child: PieChart(PieChartData(
          sectionsSpace: 2, centerSpaceRadius: 64,
          sections: [for (final a in list) PieChartSectionData(value: a.value, color: coins[a.id]!.color, title: '', radius: 36)],
        )),
      ),
      const SizedBox(height: 12),
      for (final a in list)
        ListTile(
          leading: CoinDot(coins[a.id]!, size: 32),
          title: Text(coins[a.id]!.name),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${(a.value / total * 100).toStringAsFixed(1)}%', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(money(s, a.value), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ]),
        ),
    ]);
  }
}

class _CoinsTab extends StatefulWidget {
  final AppState s;
  const _CoinsTab({required this.s});
  @override
  State<_CoinsTab> createState() => _CoinsTabState();
}

class _CoinsTabState extends State<_CoinsTab> with AutomaticKeepAliveClientMixin {
  String? sel;
  @override
  bool get wantKeepAlive => true;

  /// profit/loss of what you invested in one coin (or all), day by day, in USD
  List<ChartPt> coinSeries(String? id) {
    final s = widget.s, lots = <MapEntry<String, Lot>>[];
    for (final k in s.keys) {
      if (id != null && coinOfKey(k) != id) continue;
      for (final l in s.holds[k]!.lots ?? <Lot>[]) {
        lots.add(MapEntry(coinOfKey(k), l));
      }
    }
    if (lots.isEmpty) return [];
    final first = lots.map((e) => e.value.t).reduce(math.min), now = DateTime.now().millisecondsSinceEpoch;
    final pts = <ChartPt>[];
    for (var t = first; t <= now; t += 86400000) {
      var v = 0.0, c = 0.0;
      for (final e in lots) {
        if (e.value.t > t) continue;
        v += e.value.qty * Net.priceAt(s, e.key, t);
        c += e.value.qty * e.value.usd;
      }
      pts.add(ChartPt(t, v, c));
    }
    var v = 0.0, c = 0.0;
    for (final e in lots) {
      v += e.value.qty * s.price(e.key);
      c += e.value.qty * e.value.usd;
    }
    pts.add(ChartPt(now, v, c));
    return pts;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = widget.s, list = s.assets.where((a) => a.known).toList();
    final pts = coinSeries(sel);
    final inv = sel == null ? list.fold(0.0, (a, r) => a + r.cost) : list.where((e) => e.id == sel).fold(0.0, (a, r) => a + r.cost);
    final cur = sel == null ? list.fold(0.0, (a, r) => a + r.current) : list.where((e) => e.id == sel).fold(0.0, (a, r) => a + r.current);
    final gain = cur - inv;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(sel == null ? 'All coins' : coins[sel]!.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      Text('Profit or loss of what you invested, not the market price', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
      SizedBox(
        height: 170,
        child: pts.length < 2
            ? const Center(child: Text('Not enough history yet'))
            : LineChart(LineChartData(
                gridData: const FlGridData(show: false), titlesData: const FlTitlesData(show: false), borderData: FlBorderData(show: false),
                extraLinesData: ExtraLinesData(horizontalLines: [HorizontalLine(y: 0, color: Theme.of(context).hintColor.withOpacity(.4), dashArray: [4, 4], strokeWidth: 1)]),
                lineTouchData: LineTouchData(touchTooltipData: LineTouchTooltipData(getTooltipItems: (l) => l.map((e) {
                      final p = pts[e.spotIndex];
                      final g = p.value - p.cost;
                      return LineTooltipItem('${dateStr(p.t)}\n${money(s, g, sign: true)}  ${p.cost > 0 ? pctStr(g / p.cost * 100) : ''}', const TextStyle(fontSize: 12, fontWeight: FontWeight.w600));
                    }).toList())),
                lineBarsData: [
                  LineChartBarData(
                    spots: [for (var i = 0; i < pts.length; i++) FlSpot(i.toDouble(), (pts[i].value - pts[i].cost) * s.rate)],
                    isCurved: true, curveSmoothness: .2, barWidth: 2.6, color: tone(gain), dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(show: true, color: tone(gain).withOpacity(.12)),
                  ),
                ],
              )),
      ),
      Row(children: [
        _stat(context, 'Invested', money(s, inv)),
        _stat(context, 'Current value', money(s, cur)),
        _stat(context, 'P&L', '${money(s, gain, sign: true)}', col: tone(gain)),
      ]),
      const SizedBox(height: 12),
      ListTile(title: const Text('All coins'), selected: sel == null, onTap: () => setState(() => sel = null), trailing: Text(money(s, list.fold(0.0, (a, r) => a + r.current)))),
      for (final a in list)
        ListTile(
          leading: CoinDot(coins[a.id]!, size: 34),
          title: Text(coins[a.id]!.name),
          subtitle: Text('Invested ${money(s, a.cost)}'),
          selected: sel == a.id,
          onTap: () => setState(() => sel = a.id),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(s, a.current), style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(pctStr(a.pct), style: TextStyle(color: tone(a.gain), fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
        ),
      if (list.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Center(child: Text('Buy history is still being read…'))),
    ]);
  }

  Widget _stat(BuildContext context, String k, String v, {Color? col}) => Expanded(
        child: Container(
          margin: const EdgeInsets.all(4), padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Theme.of(context).cardColor, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 11)),
            const SizedBox(height: 4),
            FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: TextStyle(fontWeight: FontWeight.w700, color: col))),
          ]),
        ),
      );
}

// ============================================================================
// 11. Analytics: Withdrawals (coins that left the wallet, fixed at the moment they left)
// ============================================================================
class _WdTab extends StatefulWidget {
  final AppState s;
  const _WdTab({required this.s});
  @override
  State<_WdTab> createState() => _WdTabState();
}

class _WdTabState extends State<_WdTab> with AutomaticKeepAliveClientMixin {
  String? sel;
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = widget.s;
    final all = <MapEntry<String, Wd>>[];
    for (final root in s.roots) {
      for (final k in keysOf(root)) {
        for (final w in s.holds[k]?.wd ?? <Wd>[]) {
          all.add(MapEntry(k, w));
        }
      }
    }
    if (all.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text('No withdrawals.\nWhen coins leave a tracked address they are listed here.', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor))));
    }
    all.sort((a, b) => b.value.t.compareTo(a.value.t));
    final ids = <String>[];
    for (final e in all) {
      final id = coinOfKey(e.key);
      if (!ids.contains(id)) ids.add(id);
    }
    final cur = (sel != null && ids.contains(sel)) ? sel! : ids.first;
    final list = all.where((e) => coinOfKey(e.key) == cur).toList();
    final totalQty = list.fold<double>(0.0, (a, e) => a + e.value.qty);
    final totalVal = list.fold<double>(0.0, (a, e) => a + e.value.qty * e.value.usd);
    final grand = all.fold<double>(0.0, (a, e) => a + e.value.qty * e.value.usd);
    final coin = coins[cur]!;
    final hint = Theme.of(context).hintColor;
    Widget stat(String label, String value) => Expanded(
          child: Column(children: [
            Text(label, style: TextStyle(color: hint, fontSize: 12)),
            const SizedBox(height: 4),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15), textAlign: TextAlign.center),
          ]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
      Card(
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Row(children: [
            stat('All withdrawals', money(s, grand)),
            stat('${coin.sym} withdrawn', '${s.hide ? '••' : qtyStr(totalQty)} ${coin.sym}'),
            stat('Value then', money(s, totalVal)),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final id in ids)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                avatar: CoinDot(coins[id]!, size: 24),
                label: Text(coins[id]!.sym),
                selected: id == cur,
                showCheckmark: false,
                onSelected: (_) => setState(() => sel = id),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      for (final e in list)
        Card(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: ListTile(
            onTap: e.value.h.isEmpty ? null : () => _copyHash(context, e.value.h),
            isThreeLine: true,
            title: const Text('Withdrawn', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${dateTimeStr(e.value.t)}\n${netNames[netOfKey(e.key)]}${e.value.h.isEmpty ? '' : '  ·  ${hashShort(e.value.h)}'}'),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('−${s.hide ? '••' : qtyStr(e.value.qty)} ${coin.sym}', style: const TextStyle(color: red, fontWeight: FontWeight.w700)),
              Text(money(s, e.value.qty * e.value.usd)),
              Text('@ ${money(s, e.value.usd)}', style: TextStyle(color: hint, fontSize: 12)),
            ]),
          ),
        ),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text('Amounts and values are fixed at the moment of each withdrawal.', textAlign: TextAlign.center, style: TextStyle(color: hint, fontSize: 12))),
    ]);
  }
}
