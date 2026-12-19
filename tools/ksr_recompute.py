#!/usr/bin/env python3
"""Rebuild KSR ratings from round_stats using the model of kether_skill_rating.sp v3.1.

round_stats keeps every raw component of every round, so the whole history can be
replayed through the current weights instead of being thrown away. Mirrors the
plugin: raw round score -> z-score (absolute blended with carry) -> EMA.

Run this whenever a model default changes. The plugin updates ratings round by
round, so rounds already played keep whatever settings scored them until the
history is replayed - which is how a stale cfg silently ran the wrong model for
days.

Pre-v2 rows carry known defects and are compensated: dmg_witch held common damage,
special_rescues duplicated special_clears, shove_si duplicated
special_shove_saves, and witch_crowns counted any witch kill. scoring_version is
never rewritten, so running this twice gives the same answer.

Scoring version 3 (plugin 2.1) rebuilt the infected side around damage: the pin,
spit, focus and tank-support assists and every tank point carried no stable
signal about the player, so they are weighted 0 and damage carries the score.
Keep W_SURV / W_INF and SCORING_VERSION in step with the plugin defaults.

Scoring version 4 (plugin 2.3) splits infected damage: damage on standing survivors
(dmg_si_upright), damage on incapped ones (dmg_on_incapped, low weight) and tank
damage against the average tank per life (tank_dmg_rel, stored by the plugin with
the reference it had at the time). Older rows never had the split, so their whole
dmg_infected counts as standing damage, which is how they were scored; --apply
writes that backfill into dmg_si_upright so the stats screen shows it too.

A survivor charged into a kill trigger used to be logged as a single 10000 point
hit for the charger (plugin 2.3 caps a hit at the victim's 100 or 300). Those
rows are corrected here by taking the 10000 off, and --apply writes the fix.

Scoring version 5 (plugin 3.0) changes three things. The survivor score is corrected
for the length of the round. The infected score is judged against what an average
player scores with the classes that were dealt (only rows from version 4 on know
their classes; older ones keep their score). And every finished map moves its players
by how far the result was from the one their ratings predicted: players.result_adj,
part of the ladder and of the mix. The replay always predicts a map before learning
from it, so the forecast figures it prints are honest out-of-sample ones.
map_results is rebuilt along the way; maps the plugin logged keep their mixed flag.

The baselines are written together with the scoring version they belong to; the
plugin refuses baselines from another version and falls back to its seed values.

    python tools/ksr_recompute.py <db>            # dry run
    python tools/ksr_recompute.py <db> --apply    # write (a .bak copy is made first)

Stop the server (or unload the plugin) before --apply on a live database: the
plugin keeps ratings of connected players in memory and would write them back.
"""
import sqlite3, statistics as st, math, shutil, time, sys, os

if len(sys.argv) < 2 or sys.argv[1].startswith('--'):
    sys.exit('usage: ksr_recompute.py <database.sq3> [--apply]')
DB = sys.argv[1]
if not os.path.exists(DB):
    sys.exit('no such database: ' + DB)
APPLY = '--apply' in sys.argv

SCORING_VERSION = 5

W_SURV = {'dmg_survivor':0.0073,'dmg_tank':0.018,'dmg_witch_real':0.010,'common_damage':0.0,
 'common_kills':0.190,'special_clears':18.0,'special_rescues':6.0,'self_clears':45.0,'skeets':65.0,
 'skeets_melee':0.0,'deadstops':40.0,'boomer_pops':20.0,'boomer_pops_splash':-25.0,'revives':20.0,
 'medkit_gives':25.0,'jockey_blocks':4.0,'tank_play_actions':3.0,'ff_dealt':-3.0,
 'headshot_si':1.5,'survival_time':0.0,'flow_percent':0.0,'shove_si':4.0,'witch_crowns':45.0,
 'witch_kills':6.0,'rock_skeets':40.0,'chain_clear_boom':20.0,'safe_saves':8.0,'zero_ff_bonus':15.0,
 'alarm_triggers':-35.0,'charger_levels':35.0,'tongue_cuts':25.0,'special_shove_saves':10.0,
 'rock_eaten_penalty':-25.0}
W_INF = {'dmg_si_upright':0.62,'dmg_on_incapped':0.15,'tank_dmg_rel':0.62,'boomer_vomit_hits':25.0,'boomer_vomit_casts':-25.0,'pin_dps_assist':0.0,
 'pin_assists':0.0,'big_hit_assist_score':11.0,'spit_ticks_pinned':0.0,'spit_ticks_incap':0.0,
 'tank_boom_assists':0.0,'witch_assists':0.0,'spit_setup_assists':6.0,'boom_kill_assists':20.0,
 'charger_multi':0.0,'spit_multi_hits':0.0,'shared_focus':0.0,'boom_focus':0.0,'stagger_setup':0.0,
 'chain_control':40.0,'tank_support':0.0,'tank_hold_time':0.0,'tank_kills':0.0,'tank_passes':-60.0,
 'tank_wipe_bonus':0.0,'revive_interrupts':0.0,'death_charges':60.0,'hunter_pounce_dmg':0.5,
 'jockey_high_pounces':20.0}

LIFE = {'spawns_smoker':-13.5,'spawns_boomer':-19.0,'spawns_hunter':-8.5,'spawns_spitter':-15.5,
 'spawns_jockey':-9.5,'spawns_charger':-16.0}
LIFE_OFFSET = 110.0
TIME_NORM, TIME_REF = 0.5, 370.0

EMA_MIN, SHRINK, SCALE, CARRY = 0.004, 40.0, 1200.0, 0.5
MIX_SHRINK, LOW_COMPRESS = 20.0, 0.75
RESULT_RATE, RESULT_CAP, RESULT_SCALE, WIN_SCALE = 20.0, 200.0, 875.0, 450.0
RESULT_BOOST, BOOST_HALF, CAMPAIGN_SCALE = 2.0, 10.0, 375.0
MIN_ROUNDS = 50
BASE_EMA, ZC, KSR_BASE = 0.003, 3.0, 1000.0

def raw(row, team, legacy):
    g = lambda k: float(row.get(k) or 0)
    s = 0.0
    if team == 3:
        for k, w in W_INF.items(): s += g(k)*w
        if row.get('has_lives'): s += LIFE_OFFSET + sum(g(k)*w for k, w in LIFE.items())
        return s
    for k, w in W_SURV.items():
        if k in ('dmg_witch_real','common_damage','witch_kills'): continue
        if legacy and k in ('special_rescues','special_shove_saves'): continue
        if legacy and k == 'witch_crowns':
            s += g(k)*W_SURV['witch_kills']; continue
        s += g(k)*w
    if legacy: s += g('dmg_witch')*W_SURV['common_damage']
    else:
        s += g('dmg_witch')*W_SURV['dmg_witch_real']
        s += g('common_damage')*W_SURV['common_damage']
        s += g('witch_kills')*W_SURV['witch_kills']
    return s

con = sqlite3.connect(DB); con.row_factory = sqlite3.Row
con.text_factory = lambda b: b.decode('utf-8','replace')
rows = [dict(r) for r in con.execute('SELECT * FROM round_stats ORDER BY map_name,round_index,ts,id')]
TRIGGER_FIX = []
for r in rows:
    r.setdefault('scoring_version',1)
    for cl in ('common_damage','witch_kills','death_charges','hunter_pounce_dmg','jockey_high_pounces',
               'dmg_si_upright','dmg_on_incapped','tank_dmg_rel'):
        r.setdefault(cl,0)
    if r['team'] == 3 and (r['dmg_infected'] or 0) >= 10000:
        TRIGGER_FIX.append(r['id'])
        r['dmg_infected'] -= 10000 * (r['dmg_infected'] // 10000)
        if (r.get('dmg_charger') or 0) >= 10000: r['dmg_charger'] -= 10000 * (r['dmg_charger'] // 10000)
    if (r['scoring_version'] or 1) < 4:
        r['dmg_si_upright'] = r['dmg_infected']; r['dmg_on_incapped'] = 0; r['tank_dmg_rel'] = 0.0
g, cur = [], None
for r in rows:
    k = (r['map_name'], r['round_index'])
    if cur and cur['k'] == k and r['ts']-cur['t0'] <= 60: cur['rows'].append(r)
    else: cur = {'k':k,'t0':r['ts'],'rows':[r]}; g.append(cur)
g.sort(key=lambda x: x['t0'])
rounds = [x for x in g if sum(1 for r in x['rows'] if r['team']==2)>=3 and sum(1 for r in x['rows'] if r['team']==3)>=3]

for x in rounds:
    surv = [float(r.get('survival_time') or 0) for r in x['rows'] if r['team'] == 2]
    mean_time = sum(surv)/len(surv)
    x['factor'] = (TIME_REF/max(mean_time, 60.0))**TIME_NORM if mean_time > 0 else 1.0
    lives = any(r.get(k) for r in x['rows'] if r['team'] == 3 for k in LIFE)
    for r in x['rows']:
        r['has_lives'] = r['team'] == 3 and (r['scoring_version'] or 1) >= 4 and lives
        r['raw'] = raw(r, r['team'], (r['scoring_version'] or 1) < 2) if r['team'] in (2, 3) else 0.0
        if r['team'] == 2: r['raw'] *= x['factor']

seed = {2: [], 3: []}
for x in rounds[:60]:
    for r in x['rows']:
        if r['team'] in (2, 3):
            seed[r['team']].append(r['raw'])
base = {t: [st.mean(seed[t]), max(st.pstdev(seed[t]), 1.0)] for t in (2, 3)}

rating, nr = {}, {}
side_r, side_n = {}, {}
zrow = {}
adj, adj_n, map_rows = {}, {}, []

def mix(s):
    n = nr.get(s, 0)
    v = SCALE*rating[s]*n/(n + MIX_SHRINK) if n else 0.0
    return KSR_BASE + (v*LOW_COMPRESS if v < 0 else v) + adj.get(s, 0.0)

def half(x):
    """Share of the map covered plus the bonus. Rows before version 4 have no bonus, so
    survivors who made it stand in for it. None when the round has no distance."""
    sv = [r for r in x['rows'] if r['team'] == 2]
    flow = sum(min(100.0, max(0.0, float(r['flow_percent'] or 0))) for r in sv)/100.0
    if flow <= 0: return None
    if (sv[0]['scoring_version'] or 1) >= 4 and (sv[0].get('half_max_score') or 0) > 0:
        return flow/len(sv) + float(sv[0]['half_bonus'])/sv[0]['half_max_score']
    return flow/len(sv) + 0.12*sum(r['alive_end'] or 0 for r in sv)/len(sv)

# Mirrors results.sp: the first half stores rosters and forecast, the second settles.
first = None
def track(x):
    global first
    sv = [r['steamid'] for r in x['rows'] if r['team'] == 2]
    nf = [r['steamid'] for r in x['rows'] if r['team'] == 3]
    score, prev, first = half(x), first, None
    if score is None: return
    idx = x['rows'][0].get('half_index', -1)
    key = x['k'][0].lower()
    known = (x['rows'][0]['scoring_version'] or 1) >= 4 and idx in (0, 1)
    swapped = prev and prev['map'] == key and x['t0'] - prev['t'] < 3600 and (not known or idx == 1) \
        and len(set(prev['A']) & set(nf)) >= 2 and len(set(prev['B']) & set(sv)) >= 2 and len(set(prev['A']) & set(sv)) <= 1
    if not swapped:
        if not known or idx == 0:
            first = {'map': key, 't': x['t0'], 'A': sv, 'B': nf, 'score': score,
                     'gap': sum(map(mix, sv))/len(sv) - sum(map(mix, nf))/len(nf)}
        return
    margin = prev['score'] - score
    map_rows.append((x['t0'], x['k'][0], ''.join(s+';' for s in prev['A']), ''.join(s+';' for s in prev['B']),
                     prev['gap'], 1/(1+10**(-prev['gap']/WIN_SCALE)), prev['score'], score, margin))
    if abs(margin) < 0.0001: return
    d = RESULT_RATE*(max(-1.0, min(1.0, margin)) - prev['gap']/RESULT_SCALE)
    # only those who played both halves
    for team, sign in (([s for s in prev['A'] if s in nf], 1), ([s for s in prev['B'] if s in sv], -1)):
        for s in team:
            step = d*(1 + RESULT_BOOST/(1 + adj_n.get(s, 0)/BOOST_HALF))
            adj[s] = max(-RESULT_CAP, min(RESULT_CAP, adj.get(s, 0.0) + sign*step))
            adj_n[s] = adj_n.get(s, 0) + 1

for x in rounds:
    track(x)
    mem = [r for r in x['rows'] if r['team'] in (2, 3)]
    tot = {2: 0.0, 3: 0.0}; cnt = {2: 0, 3: 0}; sc = []
    for r in mem:
        v = r['raw']
        sc.append((r, r['team'], v)); tot[r['team']] += v; cnt[r['team']] += 1
    for r, t, v in sc:
        sid = r['steamid']
        mean, sd = base[t]; sd = max(sd, 1.0)
        tm = tot[t]/cnt[t] if cnt[t] else v
        z = max(-ZC, min(ZC, (1-CARRY)*((v-mean)/sd) + CARRY*((v-tm)/sd)))
        k = max(1.0/(nr.get(sid, 0)+1), EMA_MIN)
        rating[sid] = rating.get(sid, 0.0) + k*(z - rating.get(sid, 0.0))
        nr[sid] = nr.get(sid, 0)+1
        zrow[r['id']] = z
        key = (sid, t)
        ks = max(1.0/(side_n.get(key, 0)+1), EMA_MIN)
        side_r[key] = side_r.get(key, 0.0) + ks*(z - side_r.get(key, 0.0))
        side_n[key] = side_n.get(key, 0)+1
    for r, t, v in sc:
        mean, sd = base[t]; d = v-mean
        base[t] = [mean+BASE_EMA*d, math.sqrt(max(sd*sd+BASE_EMA*(d*d-sd*sd), 1.0))]

ksr = lambda s: KSR_BASE + SCALE*rating[s]*(nr[s]/(nr[s]+SHRINK)) + adj.get(s, 0.0)
P = {r['steamid']: dict(r) for r in con.execute('select * from players')}
NM = {s: (p['name'] or '?') for s, p in P.items()}
_sv = con.execute("select value from meta where key='baseline_scoring_version'").fetchone() if con.execute("select 1 from sqlite_master where name='meta'").fetchone() else None
OLD_SHRINK = SHRINK if _sv and int(_sv[0]) >= 5 else 80.0
old = lambda s: KSR_BASE + (P[s].get('result_adj') or 0.0) + SCALE*(P[s].get('rating') or 0.0)*((P[s].get('rating_rounds') or 0)/((P[s].get('rating_rounds') or 0)+OLD_SHRINK)) if s in P and (P[s].get('rating_rounds') or 0) > 0 else None
ranked = sorted((s for s in rating if nr[s] >= MIN_ROUNDS), key=ksr, reverse=True)
vals = [ksr(s) for s in ranked]
print('%d rund, %d graczy z >=%d rundami' % (len(rounds), len(ranked), MIN_ROUNDS))
if TRIGGER_FIX: print('poprawione wiersze z trafieniem 10000 (kill trigger): %s' % TRIGGER_FIX)
print('KSR: %.0f - %.0f  sd %.0f' % (min(vals), max(vals), st.pstdev(vals)))
print('baseline: ocalali srednia %.1f sd %.1f | zarazeni srednia %.1f sd %.1f\n' % (base[2][0], base[2][1], base[3][0], base[3][1]))
for i, s in enumerate(ranked, 1):
    o = old(s)
    print('%3d. %-24s KSR %6.0f +/-%3.0f  %4d rund  wyniki map %+4.0f%s' % (i, NM.get(s, '?')[:24], ksr(s), SCALE/math.sqrt(min(nr[s], 2/EMA_MIN-1)+SHRINK), nr[s], adj.get(s, 0.0), ('   (w bazie %.0f, %+.0f)' % (o, ksr(s)-o)) if o is not None else ''))
moves = sorted(((ksr(s)-old(s), s) for s in ranked if old(s) is not None), key=lambda v: abs(v[0]), reverse=True)
if moves:
    print('\nnajwieksze zmiany wzgledem bazy:')
    for d, s in moves[:10]:
        print('     %-24s %6.0f -> %6.0f  (%+.0f)' % (NM.get(s, '?')[:24], old(s), ksr(s), d))

# How good the forecasts were, each made before its map was played.
late = [m for m in map_rows[150:] if abs(m[8]) > 0.0001]
if late:
    hit = sum((m[4] > 0) == (m[8] > 0) for m in late)/len(late)
    w = [m[4] for m in late if m[8] > 0]; l = [m[4] for m in late if m[8] < 0]
    auc = sum((a > b) + 0.5*(a == b) for a in w for b in l)/(len(w)*len(l))
    print('\nprognoza mixa na %d mapach: trafiony faworyt %.1f%%, AUC %.3f' % (len(late), 100*hit, auc))
    for lo, hi in ((0, 25), (25, 50), (50, 100), (100, 9999)):
        b = [m for m in late if lo <= abs(m[4]) < hi]
        if b: print('  roznica %3d-%-4s na glowe: %3d map, faworyt wygral %3.0f%%, prognoza %3.0f%%' % (lo, hi if hi < 9999 else '', len(b),
            100*sum((m[4] > 0) == (m[8] > 0) for m in b)/len(b), 100*sum(max(m[5], 1-m[5]) for m in b)/len(b)))

# Runs of maps between the same two teams, judged by the forecast for the first one.
runs = []
for m in map_rows[150:]:
    a, b = set(m[2].split(';')) - {''}, set(m[3].split(';')) - {''}
    sign = 0
    if runs and m[0] - runs[-1]['t'] < 3*3600:
        if len(a & runs[-1]['a']) >= 3 and len(b & runs[-1]['b']) >= 3: sign = 1
        elif len(a & runs[-1]['b']) >= 3 and len(b & runs[-1]['a']) >= 3: sign = -1
    if sign: runs[-1]['sum'] += sign*max(-1.0, min(1.0, m[8])); runs[-1]['n'] += 1; runs[-1]['t'] = m[0]
    else: runs.append({'a': a, 'b': b, 't': m[0], 'gap': m[4], 'sum': max(-1.0, min(1.0, m[8])), 'n': 1})
runs = [x for x in runs if x['n'] >= 2 and x['sum'] != 0]
if runs:
    p = lambda x: 1/(1+10**(-abs(x['gap'])/CAMPAIGN_SCALE))
    print('prognoza kampanii, %d serii po 2+ mapy: faworyt wygral %.0f%%, prognoza %.0f%%' % (len(runs),
        100*sum((x['gap'] > 0) == (x['sum'] > 0) for x in runs)/len(runs), 100*sum(map(p, runs))/len(runs)))
A = '76561198153940657'
if A in rating:
    print('\nalbinos: KSR %.0f  (%d rund)' % (ksr(A), nr[A]))

if not APPLY:
    print('\nsucho - nic nie zapisano. dodaj --apply')
    sys.exit()

con.close()
shutil.copy2(DB, '%s.bak-%s' % (DB, time.strftime('%Y%m%d-%H%M%S')))
w = sqlite3.connect(DB)
have = {c[1] for c in w.execute('PRAGMA table_info(round_stats)')}
for col, d in (('dmg_si_upright', 'INTEGER NOT NULL DEFAULT 0'), ('dmg_on_incapped', 'INTEGER NOT NULL DEFAULT 0'),
               ('tank_dmg_rel', 'REAL NOT NULL DEFAULT 0.0')):
    if col not in have:
        w.execute('ALTER TABLE round_stats ADD COLUMN %s %s' % (col, d))
for rid in TRIGGER_FIX:
    w.execute('UPDATE round_stats SET dmg_infected = dmg_infected % 10000 WHERE id = ?', (rid,))
    if 'dmg_charger' in have:
        w.execute('UPDATE round_stats SET dmg_charger = dmg_charger % 10000 WHERE id = ? AND dmg_charger >= 10000', (rid,))
w.execute('UPDATE round_stats SET dmg_si_upright = dmg_infected WHERE scoring_version < 4')
have_p = {c[1] for c in w.execute('PRAGMA table_info(players)')}
for col, d in (('result_adj', 'REAL NOT NULL DEFAULT 0.0'), ('result_maps', 'INTEGER NOT NULL DEFAULT 0')):
    if col not in have_p:
        w.execute('ALTER TABLE players ADD COLUMN %s %s' % (col, d))
w.execute("CREATE TABLE IF NOT EXISTS map_results (id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL DEFAULT (strftime('%s', 'now')), "
          "map_name TEXT NOT NULL DEFAULT '', team_a TEXT NOT NULL DEFAULT '', team_b TEXT NOT NULL DEFAULT '', ksr_gap REAL NOT NULL DEFAULT 0.0, "
          "win_chance_a REAL NOT NULL DEFAULT 0.5, score_a REAL NOT NULL DEFAULT 0.0, score_b REAL NOT NULL DEFAULT 0.0, "
          "margin REAL NOT NULL DEFAULT 0.0, mixed INTEGER NOT NULL DEFAULT -1, scoring_version INTEGER NOT NULL DEFAULT 0)")
mixed = [(t, n.lower(), f) for t, n, f in w.execute('SELECT ts, map_name, mixed FROM map_results WHERE mixed >= 0')]
flag = lambda t, n: next((f for mt, mn, f in mixed if mn == n.lower() and abs(mt-t) <= 120), -1)
w.execute('DELETE FROM map_results')
w.executemany('INSERT INTO map_results (ts,map_name,team_a,team_b,ksr_gap,win_chance_a,score_a,score_b,margin,mixed,scoring_version) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
              [m + (flag(m[0], m[1]), SCORING_VERSION) for m in map_rows])
w.execute('UPDATE players SET result_adj=0.0, result_maps=0')
w.executemany('UPDATE players SET result_adj=?, result_maps=? WHERE steamid=?', [(adj[s], adj_n[s], s) for s in adj])
w.execute('UPDATE players SET rating=0.0, rating_rounds=0, rating_surv=0.0, '
          'rating_surv_rounds=0, rating_inf=0.0, rating_inf_rounds=0')
w.executemany('UPDATE players SET rating=?, rating_rounds=?, rating_surv=?, '
              'rating_surv_rounds=?, rating_inf=?, rating_inf_rounds=? WHERE steamid=?',
              [(rating[s], nr[s], side_r.get((s, 2), 0.0), side_n.get((s, 2), 0),
                side_r.get((s, 3), 0.0), side_n.get((s, 3), 0), s) for s in rating])
w.executemany('UPDATE round_stats SET rating_z=? WHERE id=?',
              [(z, i) for i, z in zrow.items()])
w.executemany('INSERT OR REPLACE INTO baselines (team,mean,sd,samples) VALUES (?,?,?,?)',
              [(t, base[t][0], base[t][1], len(rounds)) for t in (2, 3)])
w.execute("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL DEFAULT '')")
w.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('baseline_scoring_version', ?)", (str(SCORING_VERSION),))
w.commit()
print('\nzapisano: %d graczy, %d z-score rund' % (len(rating), len(zrow)))
