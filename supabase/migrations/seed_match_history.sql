-- ==========================================
-- SEED MATCH HISTORY FROM EXISTING GAMES
-- Run this AFTER creating user_match_history table
-- This will populate the periodic leaderboards with existing Arena data
-- ==========================================

INSERT INTO user_match_history (user_id, game_id, score_earned, is_win, game_mode, created_at)
SELECT 
    player1_id as user_id,
    id as game_id,
    COALESCE(player1_score, 0) + (CASE WHEN winner_id = player1_id THEN 25 ELSE 5 END) as score_earned,
    (winner_id = player1_id) as is_win,
    'arena' as game_mode,
    finished_at as created_at
FROM games
WHERE status = 'finished' AND finished_at IS NOT NULL;

INSERT INTO user_match_history (user_id, game_id, score_earned, is_win, game_mode, created_at)
SELECT 
    player2_id as user_id,
    id as game_id,
    COALESCE(player2_score, 0) + (CASE WHEN winner_id = player2_id THEN 25 ELSE 5 END) as score_earned,
    (winner_id = player2_id) as is_win,
    'arena' as game_mode,
    finished_at as created_at
FROM games
WHERE status = 'finished' AND finished_at IS NOT NULL;

-- Ayrıca All-Time tablosunun dolması için total_games kontrolü
UPDATE users SET total_games = (total_wins + total_losses) WHERE total_games = 0 AND (total_wins > 0 OR total_losses > 0);
