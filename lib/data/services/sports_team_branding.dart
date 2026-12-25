import '../models/sport_event.dart';

/// Verified visual branding for a single club/franchise.
class SportTeamBranding {
  final String logoUrl;
  final String abbr;
  final String colorHex;

  const SportTeamBranding({
    required this.logoUrl,
    required this.abbr,
    required this.colorHex,
  });
}

/// Verified visual identity for a tournament or league (emblem + subtle
/// broadcast accent hue + optional short display tag).
class CompetitionBranding {
  final String? logoUrl;
  final String accentHex;
  final String shortTag;

  const CompetitionBranding({
    required this.logoUrl,
    required this.accentHex,
    required this.shortTag,
  });
}

/// Sport-scoped team & competition visual branding catalog.
///
/// Crucially separates [footballTeams] and [basketballTeams] by [SportKind] so
/// basketball competitions (EuroLeague, EuroCup, Liga Endesa ACB, NBA) NEVER
/// fall back to football crests and instead resolve official basketball club
/// crests (from EuroLeague/EuroCup official CDNs, ESPN NBA CDN, and verified
/// ACB badges).
class SportsBrandingCatalog {
  SportsBrandingCatalog._();

  static const String _soccerLogoBase =
      'https://a.espncdn.com/i/teamlogos/soccer/500/';
  static const String _nbaLogoBase =
      'https://a.espncdn.com/i/teamlogos/nba/500/';

  /// Official competition/tournament branding keyed by normalized competition
  /// label (`SportsEventsService.normalizeSearchText`).
  static const Map<String, CompetitionBranding> competitions = {
    'laliga': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/15.png',
      accentHex: 'E84D42',
      shortTag: 'LALIGA',
    ),
    'laliga hypermotion': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/15.png',
      accentHex: 'D96B38',
      shortTag: 'LALIGA 2',
    ),
    'champions league': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/2.png',
      accentHex: '3E6BE8',
      shortTag: 'UCL',
    ),
    'europa league': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/2310.png',
      accentHex: 'E57D1E',
      shortTag: 'UEL',
    ),
    'conference league': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/ymfo5j1718775759.png',
      accentHex: '28B463',
      shortTag: 'UECL',
    ),
    'copa del rey': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/80.png',
      accentHex: 'D9A438',
      shortTag: 'COPA',
    ),
    'supercopa de espana': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/80.png',
      accentHex: 'E2A83E',
      shortTag: 'SUPERCOPA',
    ),
    'mundial': CompetitionBranding(
      logoUrl: null,
      accentHex: 'D9A438',
      shortTag: 'MUNDIAL',
    ),
    'eurocopa': CompetitionBranding(
      logoUrl: null,
      accentHex: '3B82D6',
      shortTag: 'EURO',
    ),
    'nations league': CompetitionBranding(
      logoUrl: null,
      accentHex: '3B82D6',
      shortTag: 'UNL',
    ),
    'premier league': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/23.png',
      accentHex: '8A4FE8',
      shortTag: 'PL',
    ),
    'serie a': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/12.png',
      accentHex: '2A7CE2',
      shortTag: 'SERIE A',
    ),
    'bundesliga': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/10.png',
      accentHex: 'D92B38',
      shortTag: 'BUNDES',
    ),
    'ligue 1': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/leaguelogos/soccer/500-dark/9.png',
      accentHex: '3B82D6',
      shortTag: 'LIGUE 1',
    ),
    'nba': CompetitionBranding(
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/teamlogos/leagues/500-dark/nba.png&w=500&h=500&transparent=true',
      accentHex: 'D6334C',
      shortTag: 'NBA',
    ),
    'euroliga': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/7xjtuy1554397263.png',
      accentHex: 'E87A24',
      shortTag: 'EUROLIGA',
    ),
    'eurocup': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/w54nor1554757326.png',
      accentHex: '2E8BD9',
      shortTag: 'EUROCUP',
    ),
    'liga endesa acb': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/4n3h6z1572778356.png',
      accentHex: '3C7AE6',
      shortTag: 'ACB',
    ),
    'formula 1': CompetitionBranding(
      logoUrl:
          'https://a.espncdn.com/combiner/i?img=/i/teamlogos/leagues/500/f1.png',
      accentHex: 'E1262D',
      shortTag: 'F1',
    ),
    'motogp': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/gg3c201768486075.png',
      accentHex: 'D92B38',
      shortTag: 'MOTOGP',
    ),
    'tenis': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/q7aej51769857150.png',
      accentHex: '47A66B',
      shortTag: 'ATP',
    ),
    'wta': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bddhun1768230678.png',
      accentHex: '9B4FD6',
      shortTag: 'WTA',
    ),
    'premier padel': CompetitionBranding(
      logoUrl: null,
      accentHex: '28B8C8',
      shortTag: 'PREMIER PADEL',
    ),
    'hexagon cup': CompetitionBranding(
      logoUrl: null,
      accentHex: '4C9FE6',
      shortTag: 'HEXAGON',
    ),
    'fip tour': CompetitionBranding(
      logoUrl: null,
      accentHex: '28B8C8',
      shortTag: 'FIP',
    ),
    'padel': CompetitionBranding(
      logoUrl: null,
      accentHex: '28B8C8',
      shortTag: 'PÁDEL',
    ),
    'ciclismo': CompetitionBranding(
      logoUrl: null,
      accentHex: 'E5B82E',
      shortTag: 'CICLISMO',
    ),
    'boxeo': CompetitionBranding(
      logoUrl: null,
      accentHex: 'D4353D',
      shortTag: 'BOXEO',
    ),
    'ufc': CompetitionBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/league/badge/bewnz31717531281.png',
      accentHex: 'D42A32',
      shortTag: 'UFC',
    ),
    'nfl': CompetitionBranding(
      logoUrl: 'https://a.espncdn.com/i/teamlogos/leagues/500-dark/nfl.png',
      accentHex: '2B62C6',
      shortTag: 'NFL',
    ),
  };

  /// Verified BASKETBALL club crests:
  /// - All 20+ EuroLeague 2025/26 & 2026/27 clubs (official basketball crests
  ///   from `api-live.euroleague.net` CDN — never football crests!)
  /// - Major Liga Endesa ACB / EuroCup Spanish clubs
  /// - All 30 NBA franchises
  static const Map<String, SportTeamBranding> basketballTeams = {
    // ── EuroLeague & EuroCup Official Basketball Crests ──────────────────────
    'real madrid': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/371b0d9b-9250-4c09-bda7-0686cf024657.png',
      abbr: 'RMB',
      colorHex: 'D8C39E',
    ),
    'barcelona': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/35dfa503-e417-481f-963a-bdf6f013763e.png',
      abbr: 'BAR',
      colorHex: 'A50044',
    ),
    'baskonia': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/cbc49cb0-99ce-4462-bdb7-56983ee03cf4.png',
      abbr: 'BKN',
      colorHex: '1E4CA8',
    ),
    'valencia': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjChWbHL/bc3e00b2-fea4-40be-a7ec-1e633129bde3.png',
      abbr: 'VBC',
      colorHex: 'EE7500',
    ),
    'virtus bologna': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCiezvk/a92d4c3b-9f9c-4163-8a10-bcf8fc15893e.png',
      abbr: 'VIR',
      colorHex: 'A8B0BC',
    ),
    'olimpia milano': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjChWbHH/5c2f0ab6-f86a-4df0-b2f3-f9ab92f7267b.png',
      abbr: 'MIL',
      colorHex: 'D61F33',
    ),
    'anadolu efes': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCgOCxM/a844756c-a58d-4666-93b8-48f7337bc79d.png',
      abbr: 'EFS',
      colorHex: '2357A8',
    ),
    'fenerbahce': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCiezrk/aa39750a-6203-49ee-a87d-edd0c6f0397d.png',
      abbr: 'FBB',
      colorHex: 'E5C100',
    ),
    'olympiacos': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/789423ac-3cdf-4b89-b11c-b458aa5f59a6.png',
      abbr: 'OLY',
      colorHex: 'D01729',
    ),
    'panathinaikos': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/e3dff28a-9ec6-4faf-9d96-ecbc68f75780.png',
      abbr: 'PAO',
      colorHex: '2B8A46',
    ),
    'monaco': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/89ed276a-2ba3-413f-8ea2-b3be209ca129.png',
      abbr: 'ASM',
      colorHex: 'E91514',
    ),
    'bayern munich': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/817b0e58-d595-4b09-ab0b-1e7cc26249ff.png',
      abbr: 'BAY',
      colorHex: 'DC052D',
    ),
    'partizan': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/2681304e-77dd-4331-88b1-683078c0fb49.png',
      abbr: 'PAR',
      colorHex: '9AA2AE',
    ),
    'crvena zvezda': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/d2eef4a8-62df-4fdd-9076-276004268515.png',
      abbr: 'CZV',
      colorHex: 'D41E2B',
    ),
    'maccabi tel aviv': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1b533342-78f5-4932-b714-a7d80b5826b5.png',
      abbr: 'MTA',
      colorHex: 'E6BA26',
    ),
    'hapoel tel aviv': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/cbb1c3ad-03d5-426a-b5ef-2832a4eee484.png',
      abbr: 'HTA',
      colorHex: 'D9252B',
    ),
    'zalgiris': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/0aa09358-3847-4c4e-b228-3582ee4e536d.png',
      abbr: 'ZAL',
      colorHex: '1E8E4A',
    ),
    'asvel': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/e33c6d1a-95ca-4dbc-b8cb-0201812104cc.png',
      abbr: 'ASV',
      colorHex: '8A92A0',
    ),
    'paris basketball': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/a033e5b3-0de7-48a3-98d9-d9a4b9df1f39.png',
      abbr: 'PBB',
      colorHex: '5878B8',
    ),
    'dubai basketball': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/1efae090-16e2-4963-ae47-4b94f249c244.png',
      abbr: 'DUB',
      colorHex: '4C86C6',
    ),
    'besiktas': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjHHNTU0/07707827-9461-400d-8acc-355150011194.png',
      abbr: 'BJK',
      colorHex: '9AA2AE',
    ),
    // ── Liga Endesa ACB & EuroCup Spanish Basketball Crests ──────────────────
    'unicaja': SportTeamBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/team/badge/xp0jou1792766377.png',
      abbr: 'UNI',
      colorHex: '289E50',
    ),
    'joventut': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/4867b9ca-abc6-48fd-a47f-011904a74bf8.png',
      abbr: 'CJB',
      colorHex: '289E50',
    ),
    'gran canaria': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/a074edc1-e180-4515-a876-447884b570b1.png',
      abbr: 'DGC',
      colorHex: 'E8B91C',
    ),
    'tenerife': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCgOCpC/59bf7582-6c0b-4e14-bce6-1380aad90f34.png',
      abbr: 'LLT',
      colorHex: 'E8B91C',
    ),
    'manresa': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCgOCpC/06792bed-0383-4de2-80b9-95ecca3fd973.png',
      abbr: 'MAN',
      colorHex: 'D6242C',
    ),
    'zaragoza': SportTeamBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/team/badge/yrames1721554095.png',
      abbr: 'CAZ',
      colorHex: 'D6242C',
    ),
    'girona': SportTeamBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/team/badge/lfmc951632570105.png',
      abbr: 'BGI',
      colorHex: 'D6242C',
    ),
    'coruna': SportTeamBranding(
      logoUrl:
          'https://r2.thesportsdb.com/images/media/team/badge/10iz0v1691223542.png',
      abbr: 'LCO',
      colorHex: 'E57D1E',
    ),
    'san pablo burgos': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCgOCxM/40c97670-177e-4c74-9f5f-76b528a0da86.png',
      abbr: 'SPB',
      colorHex: '2E6BC6',
    ),
    'hapoel jerusalem': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/1dU3kpCqReRp93/1BSdBWIjCiezvp/6d6e8da8-550f-4d1f-8a06-4611227e0c31.png',
      abbr: 'JLM',
      colorHex: 'D6242C',
    ),
    'turk telekom': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/4ba35608-54ca-4800-a59c-f2571e6f8e13.png',
      abbr: 'TTA',
      colorHex: '2996C8',
    ),
    'reyer venice': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/104f5074-9f23-47da-a21f-f2078db8244c.png',
      abbr: 'URV',
      colorHex: '9E1B32',
    ),
    'buducnost': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/47161285-94b3-4266-9d23-b722e8600945.png',
      abbr: 'BUD',
      colorHex: '2563C8',
    ),
    'cedevita olimpija': SportTeamBranding(
      logoUrl:
          'https://media-cdn.incrowdsports.com/73b33d13-570e-4e49-a9cb-fe806831eaa7.png',
      abbr: 'COL',
      colorHex: '269E52',
    ),
    'ulm': SportTeamBranding(
      logoUrl:
          'https://media-cdn.cortextech.io/5750bc8b-dd63-48e4-8586-10d4e5e2b4e2.png',
      abbr: 'ULM',
      colorHex: 'E87A24',
    ),

    // ── NBA (all 30 franchises) ──────────────────────────────────────────────
    'hawks': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}atl.png',
      abbr: 'ATL',
      colorHex: 'C8102E',
    ),
    'celtics': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}bos.png',
      abbr: 'BOS',
      colorHex: '008348',
    ),
    'nets': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}bkn.png',
      abbr: 'BKN',
      colorHex: '7D8594',
    ),
    'hornets': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}cha.png',
      abbr: 'CHA',
      colorHex: '008CA8',
    ),
    'bulls': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}chi.png',
      abbr: 'CHI',
      colorHex: 'CE1141',
    ),
    'cavaliers': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}cle.png',
      abbr: 'CLE',
      colorHex: '9E1B42',
    ),
    'mavericks': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}dal.png',
      abbr: 'DAL',
      colorHex: '0064B1',
    ),
    'nuggets': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}den.png',
      abbr: 'DEN',
      colorHex: '285296',
    ),
    'pistons': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}det.png',
      abbr: 'DET',
      colorHex: '1D428A',
    ),
    'warriors': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}gs.png',
      abbr: 'GSW',
      colorHex: 'FDB927',
    ),
    'rockets': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}hou.png',
      abbr: 'HOU',
      colorHex: 'CE0E2D',
    ),
    'pacers': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}ind.png',
      abbr: 'IND',
      colorHex: 'FDBB30',
    ),
    'clippers': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}lac.png',
      abbr: 'LAC',
      colorHex: 'C8102E',
    ),
    'lakers': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}lal.png',
      abbr: 'LAL',
      colorHex: '783BB5',
    ),
    'grizzlies': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}mem.png',
      abbr: 'MEM',
      colorHex: '5D76A9',
    ),
    'heat': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}mia.png',
      abbr: 'MIA',
      colorHex: 'B81838',
    ),
    'bucks': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}mil.png',
      abbr: 'MIL',
      colorHex: '006633',
    ),
    'timberwolves': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}min.png',
      abbr: 'MIN',
      colorHex: '266092',
    ),
    'pelicans': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}no.png',
      abbr: 'NOP',
      colorHex: '22528C',
    ),
    'knicks': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}ny.png',
      abbr: 'NYK',
      colorHex: 'F58426',
    ),
    'thunder': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}okc.png',
      abbr: 'OKC',
      colorHex: '007AC1',
    ),
    'magic': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}orl.png',
      abbr: 'ORL',
      colorHex: '0166C9',
    ),
    '76ers': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}phi.png',
      abbr: 'PHI',
      colorHex: '1D56B8',
    ),
    'suns': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}phx.png',
      abbr: 'PHX',
      colorHex: 'E56020',
    ),
    'trail blazers': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}por.png',
      abbr: 'POR',
      colorHex: 'E03A3E',
    ),
    'kings': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}sac.png',
      abbr: 'SAC',
      colorHex: '743EA8',
    ),
    'spurs': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}sa.png',
      abbr: 'SAS',
      colorHex: '8A92A0',
    ),
    'raptors': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}tor.png',
      abbr: 'TOR',
      colorHex: 'D91244',
    ),
    'jazz': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}utah.png',
      abbr: 'UTA',
      colorHex: '6D3BB5',
    ),
    'wizards': SportTeamBranding(
      logoUrl: '${_nbaLogoBase}wsh.png',
      abbr: 'WSH',
      colorHex: 'E31837',
    ),
  };

  /// Verified FOOTBALL club crests (strictly scoped to `SportKind.football`).
  static const Map<String, SportTeamBranding> footballTeams = {
    // ── LaLiga & Spanish clubs ───────────────────────────────────────────────
    'real madrid': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}86.png',
      abbr: 'RMA',
      colorHex: 'D8C39E',
    ),
    'barcelona': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}83.png',
      abbr: 'BAR',
      colorHex: 'A50044',
    ),
    'atletico madrid': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}1068.png',
      abbr: 'ATM',
      colorHex: 'CA3624',
    ),
    'athletic bilbao': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}93.png',
      abbr: 'ATH',
      colorHex: 'C8142F',
    ),
    'real sociedad': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}89.png',
      abbr: 'RSO',
      colorHex: '3366CC',
    ),
    'real betis': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}244.png',
      abbr: 'BET',
      colorHex: '288A00',
    ),
    'sevilla': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}243.png',
      abbr: 'SEV',
      colorHex: 'D42029',
    ),
    'valencia': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}94.png',
      abbr: 'VAL',
      colorHex: 'EE7500',
    ),
    'villarreal': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}102.png',
      abbr: 'VIL',
      colorHex: 'E5C100',
    ),
    'celta': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}85.png',
      abbr: 'CEL',
      colorHex: '6CACE4',
    ),
    'alaves': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}96.png',
      abbr: 'ALA',
      colorHex: '1D56B8',
    ),
    'rayo vallecano': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}101.png',
      abbr: 'RAY',
      colorHex: 'D6242C',
    ),
    'espanyol': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}88.png',
      abbr: 'ESP',
      colorHex: '3366CC',
    ),
    'mallorca': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}84.png',
      abbr: 'MLL',
      colorHex: 'C8142F',
    ),
    'osasuna': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}97.png',
      abbr: 'OSA',
      colorHex: 'CD0000',
    ),
    'getafe': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}2922.png',
      abbr: 'GET',
      colorHex: '1D56B8',
    ),
    'girona': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}9812.png',
      abbr: 'GIR',
      colorHex: 'C60000',
    ),
    'las palmas': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}98.png',
      abbr: 'LPA',
      colorHex: 'E5C100',
    ),
    'leganes': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}17534.png',
      abbr: 'LEG',
      colorHex: '6CACE4',
    ),
    'valladolid': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}95.png',
      abbr: 'VLL',
      colorHex: '7A2D9D',
    ),
    'elche': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}3751.png',
      abbr: 'ELC',
      colorHex: '288A00',
    ),
    'levante': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}1538.png',
      abbr: 'LEV',
      colorHex: 'C8142F',
    ),
    'deportivo': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}90.png',
      abbr: 'DEP',
      colorHex: '3366CC',
    ),
    'malaga': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}99.png',
      abbr: 'MCF',
      colorHex: '5CA8D6',
    ),
    'racing santander': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}87.png',
      abbr: 'RAC',
      colorHex: '2A8C46',
    ),
    'cadiz': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}3842.png',
      abbr: 'CAD',
      colorHex: 'E5C100',
    ),
    'granada': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}3747.png',
      abbr: 'GRA',
      colorHex: 'C8142F',
    ),
    'almeria': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}6832.png',
      abbr: 'ALM',
      colorHex: 'C8142F',
    ),
    'real oviedo': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}92.png',
      abbr: 'OVI',
      colorHex: '2664C8',
    ),
    'sporting gijon': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}3788.png',
      abbr: 'RSG',
      colorHex: 'C8142F',
    ),
    'tenerife': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}245.png',
      abbr: 'TEN',
      colorHex: '008BC4',
    ),
    'eibar': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}3752.png',
      abbr: 'EIB',
      colorHex: 'C00000',
    ),
    'cordoba': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}8447.png',
      abbr: 'COR',
      colorHex: '288A00',
    ),
    'albacete': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}2737.png',
      abbr: 'ALB',
      colorHex: 'BC0814',
    ),

    // ── Premier League ───────────────────────────────────────────────────────
    'manchester city': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}382.png',
      abbr: 'MCI',
      colorHex: '6CABDD',
    ),
    'manchester united': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}360.png',
      abbr: 'MUN',
      colorHex: 'DA020E',
    ),
    'liverpool': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}364.png',
      abbr: 'LIV',
      colorHex: 'D11317',
    ),
    'arsenal': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}359.png',
      abbr: 'ARS',
      colorHex: 'E20520',
    ),
    'chelsea': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}363.png',
      abbr: 'CHE',
      colorHex: '144992',
    ),
    'tottenham': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}367.png',
      abbr: 'TOT',
      colorHex: '6B7F9E',
    ),
    'aston villa': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}362.png',
      abbr: 'AVL',
      colorHex: '7B1F47',
    ),
    'newcastle': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}361.png',
      abbr: 'NEW',
      colorHex: '78828E',
    ),
    'nottingham forest': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}393.png',
      abbr: 'NFO',
      colorHex: 'C8102E',
    ),
    'brighton': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}331.png',
      abbr: 'BHA',
      colorHex: '1D6AD6',
    ),
    'bournemouth': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}349.png',
      abbr: 'BOU',
      colorHex: 'D92323',
    ),
    'brentford': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}337.png',
      abbr: 'BRE',
      colorHex: 'E02222',
    ),
    'crystal palace': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}384.png',
      abbr: 'CRY',
      colorHex: '2348B8',
    ),
    'everton': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}368.png',
      abbr: 'EVE',
      colorHex: '1B52C6',
    ),
    'fulham': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}370.png',
      abbr: 'FUL',
      colorHex: '8A92A0',
    ),
    'leeds united': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}357.png',
      abbr: 'LEE',
      colorHex: 'D8B94A',
    ),
    'sunderland': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}366.png',
      abbr: 'SUN',
      colorHex: 'EB172B',
    ),

    // ── Serie A / Bundesliga / Ligue 1 / Europe ──────────────────────────────
    'inter': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}110.png',
      abbr: 'INT',
      colorHex: '0052B4',
    ),
    'milan': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}103.png',
      abbr: 'MIL',
      colorHex: 'E4002B',
    ),
    'juventus': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}111.png',
      abbr: 'JUV',
      colorHex: '8A92A0',
    ),
    'napoli': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}114.png',
      abbr: 'NAP',
      colorHex: '1986D6',
    ),
    'roma': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}104.png',
      abbr: 'ROM',
      colorHex: 'A31B36',
    ),
    'atalanta': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}105.png',
      abbr: 'ATA',
      colorHex: '1D6AD6',
    ),
    'lazio': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}112.png',
      abbr: 'LAZ',
      colorHex: '74BDE7',
    ),
    'fiorentina': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}109.png',
      abbr: 'FIO',
      colorHex: '6D38B8',
    ),
    'bologna': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}107.png',
      abbr: 'BOL',
      colorHex: 'B82334',
    ),
    'como': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}2572.png',
      abbr: 'COM',
      colorHex: '4169E1',
    ),
    'bayern munich': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}132.png',
      abbr: 'BAY',
      colorHex: 'DC052D',
    ),
    'borussia dortmund': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}124.png',
      abbr: 'BVB',
      colorHex: 'E5C800',
    ),
    'bayer leverkusen': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}131.png',
      abbr: 'B04',
      colorHex: 'DA0308',
    ),
    'rb leipzig': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}11420.png',
      abbr: 'RBL',
      colorHex: 'D61C3C',
    ),
    'eintracht frankfurt': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}125.png',
      abbr: 'SGE',
      colorHex: 'D4232A',
    ),
    'stuttgart': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}134.png',
      abbr: 'VFB',
      colorHex: 'CC2229',
    ),
    'freiburg': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}126.png',
      abbr: 'SCF',
      colorHex: 'DA0308',
    ),
    'psg': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}160.png',
      abbr: 'PSG',
      colorHex: '1C4CA3',
    ),
    'marseille': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}176.png',
      abbr: 'OM',
      colorHex: '2FAEE0',
    ),
    'lyon': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}167.png',
      abbr: 'OL',
      colorHex: '2B5EC7',
    ),
    'monaco': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}174.png',
      abbr: 'MON',
      colorHex: 'E91514',
    ),
    'lille': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}166.png',
      abbr: 'LIL',
      colorHex: 'C2051B',
    ),
    'lens': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}175.png',
      abbr: 'RCL',
      colorHex: 'E09F1F',
    ),
    'benfica': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}1929.png',
      abbr: 'SLB',
      colorHex: 'CA281D',
    ),
    'porto': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}437.png',
      abbr: 'FCP',
      colorHex: '1D56C8',
    ),
    'sporting cp': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}2250.png',
      abbr: 'SCP',
      colorHex: '008127',
    ),
    'ajax': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}139.png',
      abbr: 'AJA',
      colorHex: 'DF1B27',
    ),
    'psv': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}148.png',
      abbr: 'PSV',
      colorHex: 'EF2F24',
    ),
    'feyenoord': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}142.png',
      abbr: 'FEY',
      colorHex: 'EF2F24',
    ),
    'galatasaray': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}432.png',
      abbr: 'GAL',
      colorHex: 'C42038',
    ),
    'fenerbahce': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}436.png',
      abbr: 'FEN',
      colorHex: 'E5C100',
    ),
    'besiktas': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}1895.png',
      abbr: 'BES',
      colorHex: '8A92A0',
    ),
    'olympiacos': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}435.png',
      abbr: 'OLY',
      colorHex: 'D01729',
    ),
    'panathinaikos': SportTeamBranding(
      logoUrl: '${_soccerLogoBase}443.png',
      abbr: 'PAO',
      colorHex: '2B8A46',
    ),
  };

  /// Strict sport-scoped team lookup: basketball queries NEVER return football
  /// crests and football queries NEVER return basketball crests.
  static SportTeamBranding? lookupTeam(String canonicalName, SportKind sport) {
    if (canonicalName.isEmpty) return null;
    return switch (sport) {
      SportKind.basketball => basketballTeams[canonicalName],
      SportKind.football => footballTeams[canonicalName],
      SportKind.americanFootball ||
      SportKind.tennis ||
      SportKind.padel ||
      SportKind.motorsport ||
      SportKind.other =>
        null,
    };
  }

  /// Looks up rich competition branding (logo, accent tint, short tag) by
  /// normalized competition label.
  static CompetitionBranding? lookupCompetition(String normalizedCompetition) {
    if (normalizedCompetition.isEmpty) return null;
    final exact = competitions[normalizedCompetition];
    if (exact != null) return exact;
    for (final kv in competitions.entries) {
      if (normalizedCompetition.contains(kv.key)) return kv.value;
    }
    return null;
  }

  static String? lookupCompetitionLogo(String normalizedCompetition) =>
      lookupCompetition(normalizedCompetition)?.logoUrl;

  static String? lookupCompetitionAccentHex(String normalizedCompetition) =>
      lookupCompetition(normalizedCompetition)?.accentHex;

  static final RegExp _nonAlphaNumRegex = RegExp(r'[^A-Za-zÀ-ÿ0-9\s]+');
  static final RegExp _bracketsRegex = RegExp(r'\([^)]*\)|\[[^\]]*\]');
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static const Set<String> _monogramStopWords = {
    'fc', 'cf', 'cd', 'ud', 'sd', 'ac', 'as', 'sc', 'rcd', 'bc',
    'cb', 'de', 'del', 'la', 'el',
  };

  /// Generates a clean 2–3 character uppercase broadcast monogram (e.g.,
  /// `Real Madrid` -> `RMA`, `Virtus` -> `VIR`, `Coello / Tapia` -> `C/T`).
  static String buildMonogram(String rawName) {
    // Preserve pair initials for Padel/Tennis doubles ("Coello / Tapia" -> "C/T")
    if (rawName.contains('/')) {
      final pairParts = rawName
          .split('/')
          .map((p) => p.replaceAll(_nonAlphaNumRegex, ' ').trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (pairParts.length >= 2) {
        return '${pairParts[0][0]}/${pairParts[1][0]}'.toUpperCase();
      }
    }
    final cleaned = rawName
        .replaceAll(_bracketsRegex, '')
        .replaceAll(_nonAlphaNumRegex, ' ')
        .trim();
    if (cleaned.isEmpty) return 'VS';
    final rawWords = cleaned.split(_whitespaceRegex);
    final words = <String>[];
    for (final w in rawWords) {
      if (w.isNotEmpty && !_monogramStopWords.contains(w.toLowerCase())) {
        words.add(w);
      }
    }
    final effective = words.isNotEmpty ? words : rawWords;
    if (effective.length == 1) {
      final w = effective.first;
      return w.substring(0, w.length.clamp(1, 3)).toUpperCase();
    }
    if (effective.length == 2) {
      final a = effective[0];
      final b = effective[1];
      if (a.isNotEmpty && b.length >= 2) {
        return '${a[0]}${b.substring(0, 2)}'.toUpperCase();
      }
      return '${a[0]}${b[0]}'.toUpperCase();
    }
    return '${effective[0][0]}${effective[1][0]}${effective[2][0]}'
        .toUpperCase();
  }
}
