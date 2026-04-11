-- ==========================================
-- LEADERBOARD DATA SOURCE FIX
-- Redirects All-Time leaderboard to use cumulative 'users' table columns
-- This ensures all game modes are included and data is persistent
-- ==========================================

CREATE OR REPLACE FUNCTION get_alltime_leaderboard(limit_count INTEGER DEFAULT 100)
RETURNS TABLE (
  rank BIGINT,
  user_id UUID,
  username TEXT,
  display_name TEXT,
  avatar_url TEXT,
  total_score INTEGER,
  total_wins INTEGER,
  total_games INTEGER
) AS $$
BEGIN
  RETURN QUERY
  SELECT 
    ROW_NUMBER() OVER (ORDER BY u.total_score DESC, u.total_wins DESC) as rank,
    u.id as user_id,
    u.username,
    u.display_name,
    u.avatar_url,
    u.total_score,
    u.total_wins,
    u.total_games
  FROM users u
  WHERE u.total_games > 0
  ORDER BY u.total_score DESC, u.total_wins DESC
  LIMIT limit_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION get_alltime_leaderboard(INTEGER) TO postgres, anon, authenticated, service_role;
