-- ==========================================
-- ARENA ROOM CLEANUP FIX
-- Bu migrasyon, Arena maçı bittiğinde (finish_game_with_rewards çağrıldığında)
-- oyuncuların o anki aktif Arena odalarını da otomatik olarak kapatır.
-- Böylece ana ekranda "Oyuna Dön" butonu asılı kalmaz.
-- ==========================================

CREATE OR REPLACE FUNCTION finish_game_with_rewards(p_game_id UUID, p_winner_id UUID)
RETURNS JSONB AS $$
DECLARE
  v_game games%ROWTYPE;
  v_player1_lp_award INT := 0; v_player2_lp_award INT := 0;
  v_player1_score_award INT := 0; v_player2_score_award INT := 0;
  v_player1_rating_change INT := 0; v_player2_rating_change INT := 0;
  v_player1_id UUID; v_player2_id UUID;
  v_room_id UUID;
BEGIN
  -- 1. Get fres game data
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'Game not found'); END IF;
  IF v_game.status = 'finished' THEN RETURN jsonb_build_object('success', false, 'error', 'Already finished'); END IF;
  
  v_player1_id := v_game.player1_id; 
  v_player2_id := v_game.player2_id;

  -- 2. Determine Rewards
  IF p_winner_id IS NULL THEN
     v_player1_lp_award := 3; v_player2_lp_award := 3;
     v_player1_score_award := 10; v_player2_score_award := 10;
     v_player1_rating_change := 5; v_player2_rating_change := 5;
  ELSIF p_winner_id = v_player1_id THEN
     v_player1_lp_award := 10; v_player2_lp_award := 0;
     v_player1_score_award := 25; v_player2_score_award := 5;
     v_player1_rating_change := 25; v_player2_rating_change := -15;
  ELSE
     v_player1_lp_award := 0; v_player2_lp_award := 10;
     v_player1_score_award := 5; v_player2_score_award := 25;
     v_player1_rating_change := -15; v_player2_rating_change := 25;
  END IF;

  -- 3. Update Users Stats (P1)
  UPDATE users SET 
    lp = lp + v_player1_lp_award, 
    rating = GREATEST(0, rating + v_player1_rating_change),
    total_score = total_score + COALESCE(v_game.player1_score, 0) + v_player1_score_award,
    total_games = total_games + 1,
    total_wins = CASE WHEN p_winner_id = v_player1_id THEN total_wins + 1 ELSE total_wins END,
    arena_total_games = COALESCE(arena_total_games, 0) + 1,
    arena_wins = COALESCE(arena_wins, 0) + (CASE WHEN p_winner_id = v_player1_id THEN 1 ELSE 0 END)
  WHERE id = v_player1_id;

  -- 4. Update Users Stats (P2)
  UPDATE users SET 
    lp = lp + v_player2_lp_award, 
    rating = GREATEST(0, rating + v_player2_rating_change),
    total_score = total_score + COALESCE(v_game.player2_score, 0) + v_player2_score_award,
    total_games = total_games + 1,
    total_wins = CASE WHEN p_winner_id = v_player2_id THEN total_wins + 1 ELSE total_wins END,
    arena_total_games = COALESCE(arena_total_games, 0) + 1,
    arena_wins = COALESCE(arena_wins, 0) + (CASE WHEN p_winner_id = v_player2_id THEN 1 ELSE 0 END)
  WHERE id = v_player2_id;

  -- 5. Match History
  INSERT INTO user_match_history (user_id, game_id, score_earned, is_win, game_mode)
  VALUES 
    (v_player1_id, p_game_id, COALESCE(v_game.player1_score, 0) + v_player1_score_award, (p_winner_id = v_player1_id), 'arena'),
    (v_player2_id, p_game_id, COALESCE(v_game.player2_score, 0) + v_player2_score_award, (p_winner_id = v_player2_id), 'arena');

  -- 6. Finish Game
  UPDATE games SET status = 'finished', winner_id = p_winner_id, finished_at = NOW() WHERE id = p_game_id;

  -- 7. ARENA ROOM CLEANUP (FIX)
  -- Find the active room created for this Arena match and close it
  -- find_match RPC hem game hem room oluşturur ama room'da game_id referansı yoktur.
  -- Katılımcılar üzerinden odayı bulup kapatıyoruz.
  UPDATE rooms 
  SET status = 'finished', ended_at = NOW()
  WHERE id IN (
      SELECT rp.room_id 
      FROM room_participants rp
      JOIN rooms r ON r.id = rp.room_id
      WHERE rp.user_id = v_player1_id 
        AND r.status = 'playing' 
        AND r.game_mode = 'arena'
  );

  RETURN jsonb_build_object('success', true);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
