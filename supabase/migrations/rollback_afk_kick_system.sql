-- ==========================================
-- ROLLBACK: AFK KICK SYSTEM
-- Bu dosyayı çalıştırarak add_afk_kick_system.sql değişikliklerini geri alabilirsiniz
-- ==========================================

-- 1. Trigger'ı kaldır
DROP TRIGGER IF EXISTS trg_update_participant_timestamp ON room_participants;
DROP FUNCTION IF EXISTS update_participant_timestamp();

-- 2. Eklenen sütunları kaldır
ALTER TABLE room_participants DROP COLUMN IF EXISTS missed_turns;
ALTER TABLE room_participants DROP COLUMN IF EXISTS updated_at;

-- 3. Yeni eklenen fonksiyonları kaldır
DROP FUNCTION IF EXISTS kick_afk_wordrace_players(UUID);
DROP FUNCTION IF EXISTS reset_missed_turns_for_room(UUID, UUID);
DROP FUNCTION IF EXISTS reset_room_missed_turns_on_guess();

-- 4. handle_turn_timeout'u ESKİ haline geri döndür (missed_turns olmayan versiyon)
CREATE OR REPLACE FUNCTION handle_turn_timeout(
  p_room_id UUID,
  p_user_id UUID
)
RETURNS VOID AS $$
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
  
  IF v_room.id IS NULL THEN
    RAISE EXCEPTION 'Room not found';
  END IF;

  v_config := v_room.config;
  v_game_state := COALESCE(v_room.game_state, '{"guesses": [], "results": [], "currentWordIndex": 0}'::jsonb);
  v_turn_order := ARRAY(SELECT jsonb_array_elements_text(v_config->'turnOrder')::UUID);
  v_current_turn := (v_config->>'currentTurn')::INT;
  
  IF array_length(v_turn_order, 1) > 0 THEN
      v_current_player := v_turn_order[(v_current_turn % array_length(v_turn_order, 1)) + 1];
      IF v_current_player != p_user_id THEN
        RAISE EXCEPTION 'Not your turn';
      END IF;
  END IF;

  v_word_length := length((v_room.game_words[(v_game_state->>'currentWordIndex')::INT + 1]));
  
  v_timeout_result := (
    SELECT jsonb_agg(
      jsonb_build_object(
        'letter', '?',
        'status', 'invalid'
      )
    )
    FROM generate_series(1, v_word_length)
  );

  UPDATE rooms 
  SET game_state = jsonb_set(
    jsonb_set(
        v_game_state, 
        '{guesses}', 
        (v_game_state->'guesses') || to_jsonb(repeat('?', v_word_length))
    ),
    '{results}',
    (v_game_state->'results') || jsonb_build_array(v_timeout_result)
  )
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
    SELECT status INTO v_next_player_status 
    FROM room_participants 
    WHERE room_id = p_room_id AND user_id = v_next_player_id;
    IF v_next_player_status IS NULL OR v_next_player_status IN ('active', 'playing', 'ready') THEN
      EXIT; 
    END IF;
  END LOOP;

  UPDATE rooms
  SET config = jsonb_set(
      jsonb_set(
          v_config,
          '{currentTurn}',
          to_jsonb(v_current_turn)
      ),
      '{turnStartTime}',
      to_jsonb((EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT)
  )
  WHERE id = p_room_id;

  IF jsonb_array_length(v_game_state->'guesses') + 1 >= 6 THEN
    UPDATE rooms
    SET 
      game_state = jsonb_build_object(
        'guesses', '[]'::jsonb,
        'results', '[]'::jsonb,
        'currentWordIndex', (v_game_state->>'currentWordIndex')::INT + 1
      ),
      config = jsonb_set(
        v_config,
        '{turnStartTime}',
        to_jsonb((EXTRACT(EPOCH FROM NOW()) * 1000)::BIGINT)
      )
    WHERE id = p_room_id;
  END IF;

END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
