-- ==========================================
-- MATCH HISTORY & PERIODIC LEADERBOARD FIX
-- 1. Create permanent history table
-- 2. Update reward functions to populate it
-- 3. Update periodic leaderboard functions
-- ==========================================

-- 1. Maç Geçmişi Tablosu
CREATE TABLE IF NOT EXISTS user_match_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    room_id UUID, -- Turnuva/WordRace odaları için
    game_id UUID, -- 1v1 Arena oyunları için
    score_earned INTEGER DEFAULT 0,
    is_win BOOLEAN DEFAULT false,
    game_mode TEXT, -- 'arena', 'tournament', 'word_race', 'turn_based'
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_match_history_user_date ON user_match_history(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_match_history_date ON user_match_history(created_at DESC);

-- 2. award_room_rewards Güncelleme (Turnuva/WordRace)
CREATE OR REPLACE FUNCTION award_room_rewards(p_room_id UUID)
RETURNS VOID AS $$
DECLARE
  v_room rooms%ROWTYPE;
  v_participant RECORD;
  v_rank_counter INT := 0;
  v_actual_rank INT := 0;
  v_last_score INT := -1;
  v_lp_award INT;
  v_score_award INT;
  v_mode TEXT;
BEGIN
  SELECT * INTO v_room FROM rooms WHERE id = p_room_id;
  IF NOT FOUND THEN RETURN; END IF;
  IF v_room.status = 'finished' THEN RETURN; END IF;
  v_mode := v_room.game_mode;
  IF v_mode IS NULL THEN v_mode := 'arena'; END IF;

  UPDATE rooms SET status = 'finished', ended_at = NOW() WHERE id = p_room_id;

  FOR v_participant IN 
    SELECT * FROM room_participants WHERE room_id = p_room_id AND status != 'left'
    ORDER BY score DESC, finished_at ASC NULLS LAST
  LOOP
    v_rank_counter := v_rank_counter + 1;
    IF v_participant.score != v_last_score THEN
        v_actual_rank := v_rank_counter;
        v_last_score := v_participant.score;
    END IF;
    
    IF v_actual_rank = 1 THEN v_lp_award := 50; v_score_award := 100;
        ELSIF v_actual_rank = 2 THEN v_lp_award := 25; v_score_award := 50;
        ELSIF v_actual_rank = 3 THEN v_lp_award := 10; v_score_award := 25;
        ELSE v_lp_award := 5; v_score_award := 10;
    END IF;

    -- Ana tablo güncelleme
    UPDATE users SET
        lp = lp + v_lp_award,
        total_score = total_score + v_participant.score + v_score_award, 
        total_games = total_games + 1,
        total_wins = total_wins + (CASE WHEN v_actual_rank = 1 THEN 1 ELSE 0 END),
        tournament_total_games = tournament_total_games + (CASE WHEN v_mode = 'tournament' THEN 1 ELSE 0 END),
        tournament_wins = tournament_wins + (CASE WHEN v_mode = 'tournament' AND v_actual_rank = 1 THEN 1 ELSE 0 END),
        turn_based_total_games = turn_based_total_games + (CASE WHEN v_mode = 'turn_based' THEN 1 ELSE 0 END),
        turn_based_wins = turn_based_wins + (CASE WHEN v_mode = 'turn_based' AND v_actual_rank = 1 THEN 1 ELSE 0 END),
        arena_total_games = arena_total_games + (CASE WHEN v_mode = 'arena' THEN 1 ELSE 0 END),
        arena_wins = arena_wins + (CASE WHEN v_mode = 'arena' AND v_actual_rank = 1 THEN 1 ELSE 0 END)
    WHERE id = v_participant.user_id;

    -- MAÇ GEÇMİŞİNE KAYDET (Periyodik Liderlik Tablosu İçin)
    INSERT INTO user_match_history (user_id, room_id, score_earned, is_win, game_mode)
    VALUES (v_participant.user_id, p_room_id, v_participant.score + v_score_award, (v_actual_rank = 1), v_mode);
  END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 3. finish_game_with_rewards Güncelleme (1v1 Arena)
CREATE OR REPLACE FUNCTION finish_game_with_rewards(p_game_id UUID, p_winner_id UUID)
RETURNS JSONB AS $$
DECLARE
  v_game games%ROWTYPE;
  v_player1_lp_award INT := 0; v_player2_lp_award INT := 0;
  v_player1_score_award INT := 0; v_player2_score_award INT := 0;
  v_player1_rating_change INT := 0; v_player2_rating_change INT := 0;
  v_player1_id UUID; v_player2_id UUID;
BEGIN
  SELECT * INTO v_game FROM games WHERE id = p_game_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'Game not found'); END IF;
  IF v_game.status = 'finished' THEN RETURN jsonb_build_object('success', false, 'error', 'Already finished'); END IF;
  v_player1_id := v_game.player1_id; v_player2_id := v_game.player2_id;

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

  -- Player 1 Update
  UPDATE users SET 
    lp = lp + v_player1_lp_award, rating = GREATEST(0, rating + v_player1_rating_change),
    total_score = total_score + COALESCE(v_game.player1_score, 0) + v_player1_score_award,
    total_games = total_games + 1,
    total_wins = CASE WHEN p_winner_id = v_player1_id THEN total_wins + 1 ELSE total_wins END,
    arena_total_games = COALESCE(arena_total_games, 0) + 1,
    arena_wins = COALESCE(arena_wins, 0) + (CASE WHEN p_winner_id = v_player1_id THEN 1 ELSE 0 END)
  WHERE id = v_player1_id;

  -- Player 2 Update
  UPDATE users SET 
    lp = lp + v_player2_lp_award, rating = GREATEST(0, rating + v_player2_rating_change),
    total_score = total_score + COALESCE(v_game.player2_score, 0) + v_player2_score_award,
    total_games = total_games + 1,
    total_wins = CASE WHEN p_winner_id = v_player2_id THEN total_wins + 1 ELSE total_wins END,
    arena_total_games = COALESCE(arena_total_games, 0) + 1,
    arena_wins = COALESCE(arena_wins, 0) + (CASE WHEN p_winner_id = v_player2_id THEN 1 ELSE 0 END)
  WHERE id = v_player2_id;

  -- MAÇ GEÇMİŞİNE KAYDET
  INSERT INTO user_match_history (user_id, game_id, score_earned, is_win, game_mode)
  VALUES 
    (v_player1_id, p_game_id, COALESCE(v_game.player1_score, 0) + v_player1_score_award, (p_winner_id = v_player1_id), 'arena'),
    (v_player2_id, p_game_id, COALESCE(v_game.player2_score, 0) + v_player2_score_award, (p_winner_id = v_player2_id), 'arena');

  UPDATE games SET status = 'finished', winner_id = p_winner_id, finished_at = NOW() WHERE id = p_game_id;
  RETURN jsonb_build_object('success', true);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
