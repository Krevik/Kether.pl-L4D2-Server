#if defined __ksr_extra_stats_included
	#endinput
#endif
#define __ksr_extra_stats_included

// Candidate stats: logged with every round, scored nowhere.
//
// The stats the rating already uses have given what they have to give - reweighting
// them, adding form or line-up features moved the map forecast by nothing that
// survived a check. What is left to find has to come from things nobody measured.
// Every column starts with x_, which means exactly that: recorded, not part of KSR.
// The stat_info table lists them together with the older unscored columns.
//
// None of these earns a weight until a few hundred maps show that it says something
// about the next map, not just about the one it was recorded on.
//
// Adding one takes an entry in KsrExtra and its column name in g_sExtraColumn; the
// schema, the reset and the save all run off that list.

#define XS_POLL 0.25
#define XS_PIN_SYNC 3.0
#define XS_SPAWN_SYNC 4.0
#define XS_ALONE_DIST 700.0
#define XS_WASTE_GRACE 10.0
#define XS_TTK_CAP 30.0
#define XS_FAST_CLEAR 0.75
#define XS_CLEAR_CAP 30.0

enum KsrExtra
{
	// Survivor
	XS_FiredShotgun,     // gun shots while the round is live; each group of three
	XS_FiredSmg,         // has to stay in the order shotgun, SMG, other
	XS_FiredOther,
	XS_HitShotgun,       // of those, shots that hit anything infected
	XS_HitSmg,
	XS_HitOther,
	XS_SiHitShotgun,     // shots that hit a special, tank excluded
	XS_SiHitSmg,
	XS_SiHitOther,
	XS_SiHeadShotgun,    // and hit it in the head
	XS_SiHeadSmg,
	XS_SiHeadOther,
	XS_SiKills,          // special infected finished off, tank excluded
	XS_SiTtk,            // seconds from the first survivor hit to that kill, summed
	XS_DmgTaken,         // damage from special infected while standing
	XS_DmgTakenTank,     // damage from the tank while standing
	XS_TimesBoomed,
	XS_TimesPinned,
	XS_PinnedTime,       // seconds spent pinned
	XS_PinnedDist,       // distance to the nearest standing teammate, summed per pin
	XS_PinnedAlone,      // pins with nobody standing within XS_ALONE_DIST
	XS_PillsUsed,        // pills and adrenaline
	XS_PillsGiven,
	XS_MedkitsUsed,      // on himself; kits used on others are medkit_gives
	XS_ClearCount,       // teammates freed, with a known time
	XS_ClearTime,        // seconds each of them had been pinned, summed
	XS_ClearsFast,       // within XS_FAST_CLEAR
	XS_HelpChances,      // teammate pinned within XS_ALONE_DIST while he stood free
	XS_HelpGiven,        // of those, pins he ended himself
	XS_HelpWait,         // seconds those teammates stayed pinned while he was free
	XS_ReactCount,       // of the chances, the ones where he hit or shoved the pinner
	XS_ReactTime,        // seconds from the pin to that first hit or shove, summed
	XS_AloneTime,        // seconds on his feet with nobody within XS_ALONE_DIST
	XS_UprightTime,      // seconds on his feet with at least one teammate standing
	XS_DmgCommon,        // damage from common infected while standing
	XS_DmgSpit,          // damage from spit while standing, also part of dmg_taken
	XS_SkeetsHurt,       // pouncing hunters shot down after being chipped
	XS_PopTime,          // seconds the cleanly popped boomers lived, summed
	XS_LedgeHangs,
	// Infected
	XS_PinTime,          // seconds of holding a survivor
	XS_PinsAlone,        // pins on a survivor nobody stood near
	XS_PinsSynced,       // pins within XS_PIN_SYNC of a teammate's, or during one
	XS_SpawnsSynced,     // spawns within XS_SPAWN_SYNC of a teammate's
	XS_SiAliveTime,      // seconds alive as a special, tank excluded
	XS_WastedLives,      // special lives that did no damage, no pin and no vomit
	XS_SiAttacks,        // special lives that did, before dying
	XS_SiAttackDelay,    // seconds from spawn to the first of those, summed
	XS_COUNT
};

char g_sExtraColumn[XS_COUNT][] = {
	"x_fired_shotgun",
	"x_fired_smg",
	"x_fired_other",
	"x_hit_shotgun",
	"x_hit_smg",
	"x_hit_other",
	"x_si_hit_shotgun",
	"x_si_hit_smg",
	"x_si_hit_other",
	"x_si_head_shotgun",
	"x_si_head_smg",
	"x_si_head_other",
	"x_si_kills",
	"x_si_ttk",
	"x_dmg_taken",
	"x_dmg_taken_tank",
	"x_times_boomed",
	"x_times_pinned",
	"x_pinned_time",
	"x_pinned_dist",
	"x_pinned_alone",
	"x_pills_used",
	"x_pills_given",
	"x_medkits_used",
	"x_clear_count",
	"x_clear_time",
	"x_clears_fast",
	"x_help_chances",
	"x_help_given",
	"x_help_wait",
	"x_react_count",
	"x_react_time",
	"x_alone_time",
	"x_upright_time",
	"x_dmg_common",
	"x_dmg_spit",
	"x_skeets_hurt",
	"x_pop_time",
	"x_ledge_hangs",
	"x_pin_time",
	"x_pins_alone",
	"x_pins_synced",
	"x_spawns_synced",
	"x_si_alive_time",
	"x_wasted_lives",
	"x_si_attacks",
	"x_si_attack_delay"
};

float g_fExtra[XS_COUNT][MAXPLAYERS + 1];
Handle g_hExtraTimer = null;

int g_iXsLastHitTick[MAXPLAYERS + 1];
int g_iXsLastSiTick[MAXPLAYERS + 1];
int g_iXsLastHeadTick[MAXPLAYERS + 1];
float g_fXsFirstHurt[MAXPLAYERS + 1];

int g_iXsPinner[MAXPLAYERS + 1];
int g_iXsLastPinner[MAXPLAYERS + 1];
float g_fXsPinStart[MAXPLAYERS + 1];
bool g_bXsPinSynced[MAXPLAYERS + 1];
bool g_bXsCouldHelp[MAXPLAYERS + 1][MAXPLAYERS + 1];
bool g_bXsReacted[MAXPLAYERS + 1][MAXPLAYERS + 1];
float g_fXsClearedAt[MAXPLAYERS + 1];

float g_fXsSpawnTime[MAXPLAYERS + 1];
bool g_bXsSpawnSynced[MAXPLAYERS + 1];
bool g_bXsAlive[MAXPLAYERS + 1];
int g_iXsLifeDamage[MAXPLAYERS + 1];
int g_iXsLifeVomit[MAXPLAYERS + 1];
int g_iXsLifePins[MAXPLAYERS + 1];
bool g_bXsLifeActed[MAXPLAYERS + 1];
float g_fXsWasteTime[MAXPLAYERS + 1];

// HookEventEx: these feed nothing but the log, so a missing event must not take the
// whole plugin down with it.
void HookExtraEvents()
{
	HookEventEx("weapon_fire", Event_XsWeaponFire, EventHookMode_Post);
	HookEventEx("pills_used", Event_XsPillsUsed, EventHookMode_Post);
	HookEventEx("adrenaline_used", Event_XsPillsUsed, EventHookMode_Post);
	HookEventEx("weapon_given", Event_XsWeaponGiven, EventHookMode_Post);
	HookEventEx("player_ledge_grab", Event_XsLedgeGrab, EventHookMode_Post);
}

void EnsureExtraColumns()
{
	for (int s = 0; s < view_as<int>(XS_COUNT); s++)
	{
		EnsureColumn("round_stats", g_sExtraColumn[s], "REAL NOT NULL DEFAULT 0.0");
	}
}

void ResetExtraStats(int client)
{
	for (int s = 0; s < view_as<int>(XS_COUNT); s++)
	{
		g_fExtra[s][client] = 0.0;
	}

	g_iXsLastHitTick[client] = 0;
	g_iXsLastSiTick[client] = 0;
	g_iXsLastHeadTick[client] = 0;
	g_fXsFirstHurt[client] = 0.0;
	g_iXsPinner[client] = 0;
	g_iXsLastPinner[client] = 0;
	g_fXsPinStart[client] = 0.0;
	g_bXsPinSynced[client] = false;
	g_fXsClearedAt[client] = 0.0;
	g_bXsLifeActed[client] = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bXsCouldHelp[client][i] = false;
		g_bXsCouldHelp[i][client] = false;
	}
	g_fXsSpawnTime[client] = 0.0;
	g_bXsSpawnSynced[client] = false;
	g_bXsAlive[client] = false;
	g_iXsLifeDamage[client] = 0;
	g_iXsLifeVomit[client] = 0;
	g_iXsLifePins[client] = 0;
	g_fXsWasteTime[client] = 0.0;
}

bool XsLive()
{
	return g_bRoundActive && g_bRoundLive && !g_bPaused && g_CvarEnabled.BoolValue;
}

void AddExtra(KsrExtra stat, int client, float amount)
{
	g_fExtra[stat][client] += amount;
}

void StartExtraTimer()
{
	delete g_hExtraTimer;
	g_hExtraTimer = CreateTimer(XS_POLL, Timer_XsPins, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

// Written as an update of the row just inserted. Queries on one database run in the
// order they were queued, so last_insert_rowid() is that row; the steam id and the
// round guard against the insert itself having failed.
void SaveExtraStats(int client, const char[] steamid)
{
	char query[3072];
	strcopy(query, sizeof(query), "UPDATE round_stats SET ");

	for (int s = 0; s < view_as<int>(XS_COUNT); s++)
	{
		Format(query, sizeof(query), "%s%s%s=%.2f", query, (s > 0) ? ", " : "", g_sExtraColumn[s], g_fExtra[s][client]);
	}

	Format(query, sizeof(query), "%s WHERE id=last_insert_rowid() AND steamid='%s' AND round_index=%d;",
		query, steamid, g_iRoundNumber);
	g_Db.Query(SQL_ErrorOnly, query);
}

// Lives still running when the half ends.
void CloseExtraStats()
{
	delete g_hExtraTimer;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bXsAlive[i])
		{
			AddExtra(XS_SiAliveTime, i, GetEngineTime() - g_fXsSpawnTime[i]);
			g_bXsAlive[i] = false;
		}
	}
}

// --- Survivor ---------------------------------------------------------------

public void Event_XsWeaponFire(Event event, const char[] name, bool dontBroadcast)
{
	if (!XsLive())
	{
		return;
	}

	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsValidHuman(client) || GetClientTeam(client) != TEAM_SURVIVOR)
	{
		return;
	}

	char weapon[32];
	event.GetString("weapon", weapon, sizeof(weapon));
	int gun = XsGunType(weapon);
	if (gun >= 0)
	{
		AddExtra(XsGunStat(XS_FiredShotgun, gun), client, 1.0);
	}
}

// 0 shotgun, 1 SMG, 2 any other gun, -1 not a gun. Order matches the enum.
int XsGunType(const char[] weapon)
{
	if (StrContains(weapon, "shotgun") != -1)
	{
		return 0;
	}
	if (StrContains(weapon, "smg") != -1)
	{
		return 1;
	}
	if (StrContains(weapon, "rifle") != -1 || StrContains(weapon, "sniper") != -1 || StrContains(weapon, "pistol") != -1)
	{
		return 2;
	}
	return -1;
}

KsrExtra XsGunStat(KsrExtra first, int gun)
{
	return view_as<KsrExtra>(view_as<int>(first) + gun);
}

// A shotgun blast lands as a hurt event per victim, so every counter moves at most
// once per tick: one shot, one hit, however many it went through.
//
// Aim at specials is si_hit / (fired - (hit - si_hit)): of the shots that did not go
// into the horde, the tank or a witch, how many found a special.
void XsBulletHit(int attacker, int damageType, bool special, bool headshot)
{
	if (!XsLive() || !(damageType & (DMG_BULLET | DMG_BUCKSHOT)))
	{
		return;
	}

	int weapon = GetEntPropEnt(attacker, Prop_Send, "m_hActiveWeapon");
	if (weapon <= MaxClients || !IsValidEntity(weapon))
	{
		return;
	}

	char cls[64];
	GetEntityClassname(weapon, cls, sizeof(cls));
	int gun = XsGunType(cls);
	if (gun < 0)
	{
		return;
	}

	int tick = GetGameTickCount();
	if (g_iXsLastHitTick[attacker] != tick)
	{
		g_iXsLastHitTick[attacker] = tick;
		AddExtra(XsGunStat(XS_HitShotgun, gun), attacker, 1.0);
	}
	if (special && g_iXsLastSiTick[attacker] != tick)
	{
		g_iXsLastSiTick[attacker] = tick;
		AddExtra(XsGunStat(XS_SiHitShotgun, gun), attacker, 1.0);
	}
	if (special && headshot && g_iXsLastHeadTick[attacker] != tick)
	{
		g_iXsLastHeadTick[attacker] = tick;
		AddExtra(XsGunStat(XS_SiHeadShotgun, gun), attacker, 1.0);
	}
}

// Any survivor's hit starts the clock, so it measures the team's focus as well.
void XsInfectedHurt(int victim)
{
	if (g_fXsFirstHurt[victim] <= 0.0)
	{
		g_fXsFirstHurt[victim] = GetEngineTime();
	}
}

void XsDamageTaken(int victim, int damage, bool tank)
{
	if (XsLive() && !g_bIncapped[victim])
	{
		AddExtra(tank ? XS_DmgTakenTank : XS_DmgTaken, victim, float(damage));
	}
}

void XsBoomed(int victim)
{
	if (XsLive() && GetClientTeam(victim) == TEAM_SURVIVOR)
	{
		AddExtra(XS_TimesBoomed, victim, 1.0);
	}
}

public void Event_XsPillsUsed(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (XsLive() && IsValidHuman(client))
	{
		AddExtra(XS_PillsUsed, client, 1.0);
	}
}

public void Event_XsWeaponGiven(Event event, const char[] name, bool dontBroadcast)
{
	int giver = GetClientOfUserId(event.GetInt("giver"));
	int weapon = event.GetInt("weapon");

	// 15 = pain pills, 23 = adrenaline
	if (XsLive() && IsValidHuman(giver) && GetClientTeam(giver) == TEAM_SURVIVOR && (weapon == 15 || weapon == 23))
	{
		AddExtra(XS_PillsGiven, giver, 1.0);
	}
}

void XsMedkitUsed(int healer)
{
	if (XsLive())
	{
		AddExtra(XS_MedkitsUsed, healer, 1.0);
	}
}

public void Event_XsLedgeGrab(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (XsLive() && IsValidHuman(client) && GetClientTeam(client) == TEAM_SURVIVOR)
	{
		AddExtra(XS_LedgeHangs, client, 1.0);
	}
}

void XsCommonDamage(int victim, int attackerEntity, int damage)
{
	if (!XsLive() || g_bIncapped[victim] || attackerEntity <= MaxClients || !IsValidEntity(attackerEntity))
	{
		return;
	}

	char cls[32];
	GetEntityClassname(attackerEntity, cls, sizeof(cls));
	if (StrEqual(cls, "infected"))
	{
		AddExtra(XS_DmgCommon, victim, float(damage));
	}
}

void XsSpitDamage(int victim, int damage)
{
	if (XsLive() && !g_bIncapped[victim])
	{
		AddExtra(XS_DmgSpit, victim, float(damage));
	}
}

public void OnSkeetHurt(int survivor, int hunter, int damage, bool isOverkill)
{
	if (XsLive() && IsValidHuman(survivor) && GetClientTeam(survivor) == TEAM_SURVIVOR)
	{
		AddExtra(XS_SkeetsHurt, survivor, 1.0);
	}
}

public void OnSkeetSniperHurt(int survivor, int hunter, int damage, bool isOverkill)
{
	OnSkeetHurt(survivor, hunter, damage, isOverkill);
}

// skill_detect counts a boomer's life from player_spawn; the moment he left ghost is
// the one the survivors could first do something about.
void XsBoomerPopped(int survivor, int boomer, float timeAlive)
{
	if (!XsLive())
	{
		return;
	}

	if (IsValidHuman(boomer) && g_fXsSpawnTime[boomer] > 0.0)
	{
		timeAlive = GetEngineTime() - g_fXsSpawnTime[boomer];
	}
	AddExtra(XS_PopTime, survivor, timeAlive);
}

// --- Pins -------------------------------------------------------------------

// Read off the netprops rather than the pin events: not every class has an event for
// the end of a pin, and the events already drive scored stats that this must not
// disturb. Pins shorter than the poll interval can slip through.
public Action Timer_XsPins(Handle timer)
{
	if (!g_bRoundActive || g_bRoundFinalized)
	{
		g_hExtraTimer = null;
		return Plugin_Stop;
	}

	if (!XsLive())
	{
		return Plugin_Continue;
	}

	XsCountSpacing();

	float now = GetEngineTime();
	for (int victim = 1; victim <= MaxClients; victim++)
	{
		if (!IsValidClient(victim) || GetClientTeam(victim) != TEAM_SURVIVOR)
		{
			g_iXsPinner[victim] = 0;
			continue;
		}

		int pinner = IsPlayerAlive(victim) ? L4D2_GetInfectedAttacker(victim) : 0;
		if (!IsValidClient(pinner) || GetClientTeam(pinner) != TEAM_INFECTED)
		{
			g_iXsPinner[victim] = 0;
			continue;
		}

		// The netprop can outlive the clear by a moment; that is not a second pin.
		if (g_iXsPinner[victim] != pinner && g_iXsLastPinner[victim] == pinner && (now - g_fXsClearedAt[victim]) < 0.5)
		{
			continue;
		}

		if (g_iXsPinner[victim] != pinner)
		{
			XsPinStarted(pinner, victim, now);
		}

		// Kept by whoever could have come and did not, as well as by whoever did: the
		// clear times alone only know about the pins somebody ended.
		for (int mate = 1; mate <= MaxClients; mate++)
		{
			if (g_bXsCouldHelp[victim][mate] && IsValidHuman(mate) && IsFreeSurvivor(mate))
			{
				AddExtra(XS_HelpWait, mate, XS_POLL);
			}
		}

		AddExtra(XS_PinnedTime, victim, XS_POLL);
		AddExtra(XS_PinTime, pinner, XS_POLL);
	}

	return Plugin_Continue;
}

void XsPinStarted(int pinner, int victim, float now)
{
	g_iXsPinner[victim] = pinner;
	g_iXsLastPinner[victim] = pinner;
	g_fXsPinStart[victim] = now;
	g_bXsPinSynced[victim] = false;
	g_iXsLifePins[pinner]++;
	XsActed(pinner);

	AddExtra(XS_TimesPinned, victim, 1.0);

	for (int mate = 1; mate <= MaxClients; mate++)
	{
		g_bXsCouldHelp[victim][mate] = false;
		g_bXsReacted[victim][mate] = false;
		if (mate != victim && IsValidHuman(mate) && IsFreeSurvivor(mate) && ClientDistance(mate, victim) <= XS_ALONE_DIST)
		{
			g_bXsCouldHelp[victim][mate] = true;
			AddExtra(XS_HelpChances, mate, 1.0);
		}
	}

	float dist = NearestStandingTeammate(victim);
	if (dist > 0.0)
	{
		AddExtra(XS_PinnedDist, victim, dist);
	}
	if (dist < 0.0 || dist > XS_ALONE_DIST)
	{
		AddExtra(XS_PinnedAlone, victim, 1.0);
		AddExtra(XS_PinsAlone, pinner, 1.0);
	}

	// Both halves of a joint attack get the credit, each pin once.
	for (int other = 1; other <= MaxClients; other++)
	{
		int mate = g_iXsLastPinner[other];
		if (other == victim || mate <= 0 || mate == pinner || !IsValidClient(mate))
		{
			continue;
		}
		if (g_iXsPinner[other] != mate && (now - g_fXsPinStart[other]) > XS_PIN_SYNC)
		{
			continue;
		}

		if (!g_bXsPinSynced[victim])
		{
			g_bXsPinSynced[victim] = true;
			AddExtra(XS_PinsSynced, pinner, 1.0);
		}
		if (!g_bXsPinSynced[other])
		{
			g_bXsPinSynced[other] = true;
			AddExtra(XS_PinsSynced, mate, 1.0);
		}
	}
}

// From skill_detect's clear. Smoker and charger report the pin itself in timeA and the
// whole grab in timeB; hunter and jockey only have timeA.
void XsCleared(int clearer, int pinner, int victim, int zombieClass, float timeA, float timeB)
{
	if (!XsLive() || clearer == victim || !IsValidClient(victim) || GetClientTeam(victim) != TEAM_SURVIVOR)
	{
		return;
	}

	float now = GetEngineTime();

	// A smoker can report one clear twice, as the end of the pull and of the choke.
	if (g_iXsLastPinner[victim] == pinner && g_iXsPinner[victim] == 0 && (now - g_fXsClearedAt[victim]) < 0.5)
	{
		return;
	}

	float time = ((zombieClass == ZC_SMOKER || zombieClass == ZC_CHARGER) && timeB >= 0.0) ? timeB : timeA;

	// A clear faster than the poll never showed up as a pin. Those are the best ones.
	if (IsValidClient(pinner) && g_iXsPinner[victim] != pinner)
	{
		XsPinStarted(pinner, victim, now);
	}

	if (g_bXsCouldHelp[victim][clearer])
	{
		if (!g_bXsReacted[victim][clearer] && time >= 0.0)
		{
			XsAddReaction(victim, clearer, time);
		}
		g_bXsCouldHelp[victim][clearer] = false;
		AddExtra(XS_HelpGiven, clearer, 1.0);
	}

	g_iXsPinner[victim] = 0;
	g_fXsClearedAt[victim] = now;

	if (time < 0.0)
	{
		return;
	}

	AddExtra(XS_ClearCount, clearer, 1.0);
	AddExtra(XS_ClearTime, clearer, FloatClamp(time, 0.0, XS_CLEAR_CAP));
	if (time <= XS_FAST_CLEAR)
	{
		AddExtra(XS_ClearsFast, clearer, 1.0);
	}
}

// Somebody free hit or shoved an infected. If that one is holding a teammate, this is
// how long it took him to do something about it, whoever ends up with the clear.
void XsReacted(int helper, int infected)
{
	if (!XsLive())
	{
		return;
	}

	for (int victim = 1; victim <= MaxClients; victim++)
	{
		if (g_iXsPinner[victim] == infected && g_bXsCouldHelp[victim][helper] && !g_bXsReacted[victim][helper])
		{
			XsAddReaction(victim, helper, GetEngineTime() - g_fXsPinStart[victim]);
		}
	}
}

void XsAddReaction(int victim, int helper, float time)
{
	g_bXsReacted[victim][helper] = true;
	AddExtra(XS_ReactCount, helper, 1.0);
	AddExtra(XS_ReactTime, helper, FloatClamp(time, 0.0, XS_CLEAR_CAP));
}

// Last man standing has nobody to stay with, so he is left out of both counters.
void XsCountSpacing()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHuman(i) || !IsFreeSurvivor(i))
		{
			continue;
		}

		float dist = NearestStandingTeammate(i);
		if (dist < 0.0)
		{
			continue;
		}

		AddExtra(XS_UprightTime, i, XS_POLL);
		if (dist > XS_ALONE_DIST)
		{
			AddExtra(XS_AloneTime, i, XS_POLL);
		}
	}
}

bool IsFreeSurvivor(int client)
{
	return GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client) && !g_bIncapped[client]
		&& L4D2_GetInfectedAttacker(client) <= 0;
}

float ClientDistance(int a, int b)
{
	float posA[3];
	float posB[3];
	GetClientAbsOrigin(a, posA);
	GetClientAbsOrigin(b, posB);
	return GetVectorDistance(posA, posB);
}

// -1 when no other survivor is standing.
float NearestStandingTeammate(int client)
{
	float origin[3];
	float other[3];
	GetClientAbsOrigin(client, origin);

	float best = -1.0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == client || !IsValidClient(i) || GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i) || g_bIncapped[i])
		{
			continue;
		}

		GetClientAbsOrigin(i, other);
		float dist = GetVectorDistance(origin, other);
		if (best < 0.0 || dist < best)
		{
			best = dist;
		}
	}
	return best;
}

// --- Infected lives ---------------------------------------------------------

void XsSpawned(int client)
{
	float now = GetEngineTime();

	g_fXsFirstHurt[client] = 0.0;
	g_fXsWasteTime[client] = 0.0;
	g_fXsSpawnTime[client] = now;
	g_bXsSpawnSynced[client] = false;
	g_bXsAlive[client] = true;
	g_iXsLifeDamage[client] = g_iDamageAsInfected[client];
	g_iXsLifeVomit[client] = g_iBoomerVomitHits[client];
	g_iXsLifePins[client] = 0;
	g_bXsLifeActed[client] = false;

	for (int mate = 1; mate <= MaxClients; mate++)
	{
		if (mate == client || g_fXsSpawnTime[mate] <= 0.0 || (now - g_fXsSpawnTime[mate]) > XS_SPAWN_SYNC
			|| !IsValidHuman(mate) || GetClientTeam(mate) != TEAM_INFECTED)
		{
			continue;
		}

		if (!g_bXsSpawnSynced[client])
		{
			g_bXsSpawnSynced[client] = true;
			AddExtra(XS_SpawnsSynced, client, 1.0);
		}
		if (!g_bXsSpawnSynced[mate])
		{
			g_bXsSpawnSynced[mate] = true;
			AddExtra(XS_SpawnsSynced, mate, 1.0);
		}
	}
}

void XsInfectedDied(int victim, int attacker, bool tank)
{
	float now = GetEngineTime();

	if (!tank && XsLive() && IsValidHuman(attacker) && GetClientTeam(attacker) == TEAM_SURVIVOR)
	{
		float ttk = (g_fXsFirstHurt[victim] > 0.0) ? (now - g_fXsFirstHurt[victim]) : 0.0;
		AddExtra(XS_SiKills, attacker, 1.0);
		AddExtra(XS_SiTtk, attacker, FloatClamp(ttk, 0.0, XS_TTK_CAP));
	}
	g_fXsFirstHurt[victim] = 0.0;

	if (!g_bXsAlive[victim])
	{
		return;
	}
	g_bXsAlive[victim] = false;

	// A special that turned into the tank never died, it is simply no longer one.
	AddExtra(XS_SiAliveTime, victim, now - g_fXsSpawnTime[victim]);
	if (tank)
	{
		return;
	}

	if (g_iDamageAsInfected[victim] == g_iXsLifeDamage[victim] && g_iBoomerVomitHits[victim] == g_iXsLifeVomit[victim]
		&& g_iXsLifePins[victim] == 0)
	{
		AddExtra(XS_WastedLives, victim, 1.0);
		g_fXsWasteTime[victim] = now;
	}
}

// First thing this life achieved: a pin, a hit or a vomit.
void XsActed(int client)
{
	if (!g_bXsAlive[client] || g_bXsLifeActed[client])
	{
		return;
	}

	g_bXsLifeActed[client] = true;
	AddExtra(XS_SiAttacks, client, 1.0);
	AddExtra(XS_SiAttackDelay, client, GetEngineTime() - g_fXsSpawnTime[client]);
}

// Spit and a popped boomer do their work after the death that was just written off.
void XsStillUseful(int client)
{
	XsActed(client);

	if (g_fXsWasteTime[client] > 0.0 && (GetEngineTime() - g_fXsWasteTime[client]) <= XS_WASTE_GRACE)
	{
		AddExtra(XS_WastedLives, client, -1.0);
	}
	g_fXsWasteTime[client] = 0.0;
}

// The tank takes over a living special without a death event.
void XsBecameTank(int client)
{
	if (g_bXsAlive[client])
	{
		AddExtra(XS_SiAliveTime, client, GetEngineTime() - g_fXsSpawnTime[client]);
		g_bXsAlive[client] = false;
	}
}
