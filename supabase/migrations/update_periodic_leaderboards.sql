-- ==========================================
-- PERIODIC LEADERBOARD UPDATE
-- Switches Daily, Weekly, Monthly, Yearly leaderboards
-- to use the new permanent 'user_match_history' table.
-- ==========================================

-- 1. GÜNLÜK LEADERBOARD
CREATE OR REPLACE FUNCTION get_daily_leaderboard(limit_count INTEGER DEFAULT 100)
RETURNS TABLE (
  rank BIGINT,
  user_id UUID,
  username TEXT,
  display_name TEXT,
  avatar_url TEXT,
  daily_score INTEGER,
  daily_wins INTEGER,
  daily_games INTEGER
) AS $$
BEGIN
  RETURN QUERY
  WITH daily_stats AS (
    SELECT 
      mh.user_id,
      SUM(mh.score_earned)::INTEGER as score,
      COUNT(CASE WHEN mh.is_win THEN 1 END)::INTEGER as wins,
      COUNT(*)::INTEGER as games
    FROM user_match_history mh
    WHERE mh.created_at >= NOW() - INTERVAL '24 hours'
    GROUP BY mh.user_id
  )
  SELECT 
    ROW_NUMBER() OVER (ORDER BY ds.score DESC, ds.wins DESC) as rank,
    u.id as user_id,
    u.username,
    u.display_name,
    u.avatar_url,
    COALESCE(ds.score, 0),
    COALESCE(ds.wins, 0),
    COALESCE(ds.games, 0)
  FROM users u
  JOIN daily_stats ds ON ds.user_id = u.id
  ORDER BY ds.score DESC, ds.wins DESC
  LIMIT limit_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 2. HAFTALIK LEADERBOARD
CREATE OR REPLACE FUNCTION get_weekly_leaderboard(limit_count INTEGER DEFAULT 100)
RETURNS TABLE (
  rank BIGINT,
  user_id UUID,
  username TEXT,
  display_name TEXT,
  avatar_url TEXT,
  weekly_score INTEGER,
  weekly_wins INTEGER,
  weekly_games INTEGER
) AS $$
BEGIN
  RETURN QUERY
  WITH weekly_stats AS (
    SELECT 
      mh.user_id,
      SUM(mh.score_earned)::INTEGER as score,
      COUNT(CASE WHEN mh.is_win THEN 1 END)::INTEGER as wins,
      COUNT(*)::INTEGER as games
    FROM user_match_history mh
    WHERE mh.created_at >= NOW() - INTERVAL '7 days'
    GROUP BY mh.user_id
  )
  SELECT 
    ROW_NUMBER() OVER (ORDER BY ws.score DESC, ws.wins DESC) as rank,
    u.id as user_id,
    u.username,
    u.display_name,
    u.avatar_url,
    COALESCE(ws.score, 0),
    COALESCE(ws.wins, 0),
    COALESCE(ws.games, 0)
  FROM users u
  JOIN weekly_stats ws ON ws.user_id = u.id
  ORDER BY ws.score DESC, ws.wins DESC
  LIMIT limit_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 3. AYLIK LEADERBOARD
CREATE OR REPLACE FUNCTION get_monthly_leaderboard(limit_count INTEGER DEFAULT 100)
RETURNS TABLE (
  rank BIGINT,
  user_id UUID,
  username TEXT,
  display_name TEXT,
  avatar_url TEXT,
  monthly_score INTEGER,
  monthly_wins INTEGER,
  monthly_games INTEGER
) AS $$
BEGIN
  RETURN QUERY
  WITH monthly_stats AS (
    SELECT 
      mh.user_id,
      SUM(mh.score_earned)::INTEGER as score,
      COUNT(CASE WHEN mh.is_win THEN 1 END)::INTEGER as wins,
      COUNT(*)::INTEGER as games
    FROM user_match_history mh
    WHERE mh.created_at >= NOW() - INTERVAL '30 days'
    GROUP BY mh.user_id
  )
  SELECT 
    ROW_NUMBER() OVER (ORDER BY ms.score DESC, ms.wins DESC) as rank,
    u.id as user_id,
    u.username,
    u.display_name,
    u.avatar_url,
    COALESCE(ms.score, 0),
    COALESCE(ms.wins, 0),
    COALESCE(ms.games, 0)
  FROM users u
  JOIN monthly_stats ms ON ms.user_id = u.id
  ORDER BY ms.score DESC, ms.wins DESC
  LIMIT limit_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 4. YILLIK LEADERBOARD
CREATE OR REPLACE FUNCTION get_yearly_leaderboard(limit_count INTEGER DEFAULT 100)
RETURNS TABLE (
  rank BIGINT,
  user_id UUID,
  username TEXT,
  display_name TEXT,
  avatar_url TEXT,
  yearly_score INTEGER,
  yearly_wins INTEGER,
  yearly_games INTEGER
) AS $$
BEGIN
  RETURN QUERY
  WITH yearly_stats AS (
    SELECT 
      mh.user_id,
      SUM(mh.score_earned)::INTEGER as score,
      COUNT(CASE WHEN mh.is_win THEN 1 END)::INTEGER as wins,
      COUNT(*)::INTEGER as games
    FROM user_match_history mh
    WHERE mh.created_at >= NOW() - INTERVAL '365 days'
    GROUP BY mh.user_id
  )
  SELECT 
    ROW_NUMBER() OVER (ORDER BY ys.score DESC, ys.wins DESC) as rank,
    u.id as user_id,
    u.username,
    u.display_name,
    u.avatar_url,
    COALESCE(ys.score, 0),
    COALESCE(ys.wins, 0),
    COALESCE(ys.games, 0)
  FROM users u
  JOIN yearly_stats ys ON ys.user_id = u.id
  ORDER BY ys.score DESC, ys.wins DESC
  LIMIT limit_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
