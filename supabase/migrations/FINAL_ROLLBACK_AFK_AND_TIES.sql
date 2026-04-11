-- ==========================================
-- TAM KAPSAMLI GERİ ALMA SCRIPT'İ (FULL ROLLBACK)
-- Bu dosya AFK Kick ve Beraberlik Ödül sistemini tamamen kaldırır.
-- ==========================================

-- 1. Yeni Eklenen Fonksiyonları ve Tetikleyicileri Sil
DROP TRIGGER IF EXISTS trg_update_participant_timestamp ON room_participants;
DROP FUNCTION IF EXISTS update_participant_timestamp();
DROP FUNCTION IF EXISTS kick_afk_wordrace_players(UUID);
DROP FUNCTION IF EXISTS reset_missed_turns_for_room(UUID, UUID);
DROP FUNCTION IF EXISTS ping_room_participant(UUID, UUID);

-- 2. room_participants Tablosundaki Sütunları Temizle
ALTER TABLE room_participants DROP COLUMN IF EXISTS missed_turns;
ALTER TABLE room_participants DROP COLUMN IF EXISTS updated_at;

-- 3. award_room_rewards Fonksiyonunu Eski Haline Döndür (Beraberlik mantığı olmayan versiyon)
CREATE OR REPLACE FUNCTION award_room_rewards(p_room_id UUID)
RETURNS VOID AS $$
DECLARE
  v_room rooms%ROWTYPE;
  v_participant RECORD;
  v_rank INT := 0;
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
    SELECT * FROM room_participants 
    WHERE room_id = p_room_id AND status != 'left'
    ORDER BY score DESC, finished_at ASC NULLS LAST
  LOOP
    v_rank := v_rank + 1;
    
    IF v_rank = 1 THEN 
        v_lp_award := 50; v_score_award := 100;
    ELSIF v_rank = 2 THEN 
        v_lp_award := 25; v_score_award := 50;
    ELSIF v_rank = 3 THEN 
        v_lp_award := 10; v_score_award := 25;
    ELSE 
        v_lp_award := 5; v_score_award := 10;
    END IF;

    UPDATE users SET
        lp = lp + v_lp_award,
        total_score = total_score + v_participant.score + v_score_award, 
        total_games = total_games + 1,
        total_wins = total_wins + (CASE WHEN v_rank = 1 THEN 1 ELSE 0 END),
        tournament_total_games = tournament_total_games + (CASE WHEN v_mode = 'tournament' THEN 1 ELSE 0 END),
        tournament_wins = tournament_wins + (CASE WHEN v_mode = 'tournament' AND v_rank = 1 THEN 1 ELSE 0 END),
        tournament_2nd = tournament_2nd + (CASE WHEN v_mode = 'tournament' AND v_rank = 2 THEN 1 ELSE 0 END),
        tournament_3rd = tournament_3rd + (CASE WHEN v_mode = 'tournament' AND v_rank = 3 THEN 1 ELSE 0 END),
        arena_total_games = arena_total_games + (CASE WHEN v_mode = 'arena' THEN 1 ELSE 0 END),
        arena_wins = arena_wins + (CASE WHEN v_mode = 'arena' AND v_rank = 1 THEN 1 ELSE 0 END),
        turn_based_total_games = turn_based_total_games + (CASE WHEN v_mode = 'turn_based' THEN 1 ELSE 0 END),
        turn_based_wins = turn_based_wins + (CASE WHEN v_mode = 'turn_based' AND v_rank = 1 THEN 1 ELSE 0 END)
    WHERE id = v_participant.user_id;
  END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 4. handle_turn_timeout Fonksiyonunu Eski Haline Döndür (missed_turns ve 3 kick mantığı olmayan versiyon)
CREATE OR REPLACE FUNCTION handle_turn_timeout(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS JSONB AS $$
DECLARE
  v_room rooms%ROWTYPE;
  v_game_state JSONB;
  v_config JSONB;
  v_turn_order UUID[];
  v_current_turn INT;
  v_current_player UUID;
  v_timeout_result JSONB;
  v_word_length INT;
  v_turn_order_json JSONB;
  v_max_players INT;
  v_loop_count INT;
  v_next_turn_index INT;
  v_next_player_id UUID;
  v_next_player_status participant_status;
BEGIN
  SELECT * INTO v_room FROM rooms WHERE id = p_room_id FOR UPDATE;
  IF v_room.id IS NULL OR v_room.status != 'playing' THEN
    RETURN jsonb_build_object('success', false);
  END IF;

  v_config := v_room.config;
  v_game_state := COALESCE(v_room.game_state, '{"guesses": [], "results": [], "currentWordIndex": 0}'::jsonb);
  v_turn_order := ARRAY(SELECT jsonb_array_elements_text(v_config->'turnOrder')::UUID);
  v_current_turn := (v_config->>'currentTurn')::INT;
  
  v_word_length := length((v_room.game_words[(v_game_state->>'currentWordIndex')::INT + 1]));
  v_timeout_result := (SELECT jsonb_agg(jsonb_build_object('letter', '?', 'status', 'invalid')) FROM generate_series(1, v_word_length));

  UPDATE rooms SET game_state = jsonb_set(jsonb_set(v_game_state, '{guesses}', (v_game_state->'guesses') || to_jsonb(repeat('?', v_word_length))), '{results}', (v_game_state->'results') || jsonb_build_array(v_timeout_result))
  WHERE id = p_room_id;

  v_turn_order_json := v_room.config->'turnOrder';
  v_max_players := jsonb_array_length(v_turn_order_json);
  v_loop_count := 0;
  LOOP
    v_current_turn := v_current_turn + 1;
    v_loop_count := v_loop_count + 1;
    IF v_loop_count > v_max_players THEN EXIT; END IF;
    v_next_turn_index := v_current_turn % v_max_players;
    v_next_player_id := (v_turn_order_json->>v_next_turn_index)::UUID;
    SELECT status INTO v_next_player_status FROM room_participants WHERE room_id = p_room_id AND user_id = v_next_player_id;
    IF v_next_player_status IS NULL OR v_next_player_status IN ('active', 'playing', 'ready') THEN EXIT; END IF;
  END LOOP;

  UPDATE rooms SET config = jsonb_set(jsonb_set(v_config, '{currentTurn}', to_jsonb(v_current_turn)), '{turnStartTime}', to_jsonb((EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT))
  WHERE id = p_room_id;

  IF jsonb_array_length(v_game_state->'guesses') + 1 >= 6 THEN
    UPDATE rooms SET game_state = jsonb_build_object('guesses', '[]'::jsonb, 'results', '[]'::jsonb, 'currentWordIndex', (v_game_state->>'currentWordIndex')::INT + 1),
    config = jsonb_set(v_config, '{turnStartTime}', to_jsonb((EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT)) WHERE id = p_room_id;
  END IF;

  RETURN jsonb_build_object('success', true);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION award_room_rewards(UUID) TO postgres, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION handle_turn_timeout(UUID, UUID) TO postgres, anon, authenticated, service_role;
