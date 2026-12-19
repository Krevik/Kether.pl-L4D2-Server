#if defined __ksr_results_included
	#endinput
#endif
#define __ksr_results_included

// Map-result correction.
//
// The round score only sees what the events can see. Positioning, calls, when to
// push, who keeps a team alive - none of it has an event, but all of it shows up in
// who wins the map. So after every finished map the margin is compared with the one
// the mix numbers expected, and every player on the team that did better moves up a
// little, everyone on the other one down by the same amount. With teams changing
// from night to night the part that is not really his averages out, and what stays
// is what the stats miss about him. New players move faster at first: their number is
// the least certain one in the lobby.
//
// Replayed map by map over history, always predicting before learning, this lifted
// the mix forecast on maps not used for tuning from 0.57 to 0.61 AUC. A coin toss
// is 0.50; the ceiling, judged by how often the same two teams repeat a result, is
// around 0.63. tools/ksr_recompute.py replays the same rule - keep them in step.

float MapWinChance(float perHeadGap)
{
	return 1.0 / (1.0 + Pow(10.0, -perHeadGap / KSR_WIN_SCALE));
}

// Chance of coming out ahead over the maps from here on, if the teams stay as they are.
float CampaignWinChance(float perHeadGap)
{
	return 1.0 / (1.0 + Pow(10.0, -perHeadGap / KSR_CAMPAIGN_SCALE));
}

// Called once per half, before the half is scored.
void TrackMapResult()
{
	char surv[KSR_ROSTER_MAX][32];
	char inf[KSR_ROSTER_MAX][32];
	int survCount = 0;
	int infCount = 0;
	float survSum = 0.0;
	float infSum = 0.0;
	float flow = 0.0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHuman(i) || !g_bWasLive[i] || !g_bProfileLoaded[i])
		{
			continue;
		}

		int team = GetClientTeam(i);
		if (team == TEAM_SURVIVOR && survCount < KSR_ROSTER_MAX)
		{
			if (!GetPlayerSteamId(i, surv[survCount], sizeof(surv[])))
			{
				continue;
			}
			survCount++;
			survSum += GetMixRating(i);
			flow += FloatClamp(g_fFlowBest[i], 0.0, 100.0) / 100.0;
		}
		else if (team == TEAM_INFECTED && infCount < KSR_ROSTER_MAX)
		{
			if (!GetPlayerSteamId(i, inf[infCount], sizeof(inf[])))
			{
				continue;
			}
			infCount++;
			infSum += GetMixRating(i);
		}
	}

	bool usable = !g_bMapEnding && survCount >= 3 && infCount >= 3 && flow > 0.0 && g_iHalfMaxScore > 0;
	if (!usable)
	{
		g_bHalfStored = false;
		return;
	}

	// Share of the map covered plus the bonus, per head, so 4v3 halves compare.
	float score = flow / float(survCount) + g_fHalfBonus / float(g_iHalfMaxScore);

	if (g_iHalfIndex == 0)
	{
		g_bHalfStored = true;
		strcopy(g_sHalfMap, sizeof(g_sHalfMap), g_sMapName);
		g_fHalfScoreA = score;
		g_fHalfGap = survSum / float(survCount) - infSum / float(infCount);
		g_iHalfTeamA = survCount;
		g_iHalfTeamB = infCount;
		for (int i = 0; i < survCount; i++)
		{
			strcopy(g_sHalfTeamA[i], sizeof(g_sHalfTeamA[]), surv[i]);
		}
		for (int i = 0; i < infCount; i++)
		{
			strcopy(g_sHalfTeamB[i], sizeof(g_sHalfTeamB[]), inf[i]);
		}
		g_iHalfMixed = TeamsMatchLastMix() ? 1 : 0;
		return;
	}

	if (!g_bHalfStored || !StrEqual(g_sHalfMap, g_sMapName))
	{
		return;
	}
	g_bHalfStored = false;

	// The sides have to have swapped. After a reshuffle between the halves there is
	// no such thing as the team that won the map.
	if (CountShared(g_sHalfTeamA, g_iHalfTeamA, inf, infCount) < 2
		|| CountShared(g_sHalfTeamB, g_iHalfTeamB, surv, survCount) < 2
		|| CountShared(g_sHalfTeamA, g_iHalfTeamA, surv, survCount) > 1)
	{
		return;
	}

	// Only for those who played both halves. One map in five has somebody leave or
	// join in between, and neither he nor his stand-in made that result.
	SettleMap(g_fHalfScoreA, score, inf, infCount, surv, survCount);
}

void SettleMap(float scoreA, float scoreB, const char[][] secondA, int secondACount, const char[][] secondB, int secondBCount)
{
	float margin = scoreA - scoreB;
	float clipped = FloatClamp(margin, -1.0, 1.0);

	LogMapResult(scoreA, scoreB, margin);

	float rate = g_CvarResultRate.FloatValue;
	if (rate <= 0.0 || FloatAbs(margin) < 0.0001)
	{
		return;
	}

	float delta = rate * (clipped - g_fHalfGap / g_CvarResultScale.FloatValue);

	for (int i = 0; i < g_iHalfTeamA; i++)
	{
		if (InRoster(g_sHalfTeamA[i], secondA, secondACount))
		{
			AddResultCorrection(g_sHalfTeamA[i], delta);
		}
	}
	for (int i = 0; i < g_iHalfTeamB; i++)
	{
		if (InRoster(g_sHalfTeamB[i], secondB, secondBCount))
		{
			AddResultCorrection(g_sHalfTeamB[i], -delta);
		}
	}
}

// By steam id rather than client index: the rosters are kept that way.
void AddResultCorrection(const char[] steamid, float delta)
{
	float cap = g_CvarResultCap.FloatValue;
	float boost = g_CvarResultBoost.FloatValue;

	// The boost is worked out in the query as well as in memory, because the number
	// of maps of a player who already left is only known to the database.
	char query[512];
	Format(query, sizeof(query),
		"UPDATE players SET result_adj = MAX(%.2f, MIN(%.2f, result_adj + (%.6f) * (1.0 + %.4f / (1.0 + result_maps / %.1f)))), "
		... "result_maps = result_maps + 1 WHERE steamid='%s';",
		-cap, cap, delta, boost, KSR_BOOST_HALF, steamid);
	g_Db.Query(SQL_ErrorOnly, query);

	int client = FindOnlineClientBySteamId(steamid);
	if (client > 0 && g_bProfileLoaded[client])
	{
		delta *= 1.0 + boost / (1.0 + float(g_iResultMaps[client]) / KSR_BOOST_HALF);
		g_fResultAdj[client] = FloatClamp(g_fResultAdj[client] + delta, -cap, cap);
		g_iResultMaps[client]++;
	}
}

void LogMapResult(float scoreA, float scoreB, float margin)
{
	char teamA[KSR_ROSTER_MAX * 33 + 2];
	char teamB[KSR_ROSTER_MAX * 33 + 2];
	JoinRoster(g_sHalfTeamA, g_iHalfTeamA, teamA, sizeof(teamA));
	JoinRoster(g_sHalfTeamB, g_iHalfTeamB, teamB, sizeof(teamB));

	char escMap[129];
	g_Db.Escape(g_sHalfMap, escMap, sizeof(escMap));

	char query[1536];
	Format(query, sizeof(query),
		"INSERT INTO map_results (map_name, team_a, team_b, ksr_gap, win_chance_a, score_a, score_b, margin, mixed, scoring_version) "
		... "VALUES ('%s', '%s', '%s', %.2f, %.4f, %.4f, %.4f, %.4f, %d, %d);",
		escMap, teamA, teamB, g_fHalfGap, MapWinChance(g_fHalfGap), scoreA, scoreB, margin, g_iHalfMixed, KSR_SCORING_VERSION);
	g_Db.Query(SQL_ErrorOnly, query);
}

// Every id is followed by a separator, so one id can never match inside another.
void JoinRoster(const char[][] roster, int count, char[] buffer, int size)
{
	buffer[0] = '\0';
	for (int i = 0; i < count; i++)
	{
		StrCat(buffer, size, roster[i]);
		StrCat(buffer, size, ";");
	}
}

bool InRoster(const char[] steamid, const char[][] roster, int count)
{
	for (int i = 0; i < count; i++)
	{
		if (StrEqual(steamid, roster[i]))
		{
			return true;
		}
	}
	return false;
}

int CountShared(const char[][] a, int countA, const char[][] b, int countB)
{
	int shared = 0;
	for (int i = 0; i < countA; i++)
	{
		for (int j = 0; j < countB; j++)
		{
			if (StrEqual(a[i], b[j]))
			{
				shared++;
				break;
			}
		}
	}
	return shared;
}

void RememberMixTeams()
{
	g_sMixTeam[0][0] = '\0';
	g_sMixTeam[1][0] = '\0';

	char steamid[32];
	for (int i = 0; i < g_iPlannedSurvCount; i++)
	{
		if (GetPlayerSteamId(g_iPlannedSurv[i], steamid, sizeof(steamid)))
		{
			StrCat(g_sMixTeam[0], sizeof(g_sMixTeam[]), steamid);
			StrCat(g_sMixTeam[0], sizeof(g_sMixTeam[]), ";");
		}
	}
	for (int i = 0; i < g_iPlannedInfCount; i++)
	{
		if (GetPlayerSteamId(g_iPlannedInf[i], steamid, sizeof(steamid)))
		{
			StrCat(g_sMixTeam[1], sizeof(g_sMixTeam[]), steamid);
			StrCat(g_sMixTeam[1], sizeof(g_sMixTeam[]), ";");
		}
	}
}

bool TeamsMatchLastMix()
{
	if (g_sMixTeam[0][0] == '\0')
	{
		return false;
	}

	return (RosterInside(g_sHalfTeamA, g_iHalfTeamA, g_sMixTeam[0]) && RosterInside(g_sHalfTeamB, g_iHalfTeamB, g_sMixTeam[1]))
		|| (RosterInside(g_sHalfTeamA, g_iHalfTeamA, g_sMixTeam[1]) && RosterInside(g_sHalfTeamB, g_iHalfTeamB, g_sMixTeam[0]));
}

bool RosterInside(const char[][] roster, int count, const char[] joined)
{
	for (int i = 0; i < count; i++)
	{
		if (StrContains(joined, roster[i]) == -1)
		{
			return false;
		}
	}
	return true;
}
