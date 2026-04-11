-- ==========================================
-- AFK KICK SYSTEM
-- Handles both Word Race (simultaneous) and Turn-Based Tournament modes
-- Players who don't play for 2 consecutive turns get kicked
-- ==========================================

-- =====================
-- PART 1: room_participants tablosuna missed_turns ve updated_at ekle
-- =====================
ALTER TABLE room_participants ADD COLUMN IF NOT EXISTS missed_turns INT DEFAULT 0;
ALTER TABLE room_participants ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

-- updated_at otomatik güncelleme trigger'ı
CREATE OR REPLACE FUNCTION update_participant_timestamp()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_update_participant_timestamp ON room_participants;
CREATE TRIGGER trg_update_participant_timestamp
BEFORE UPDATE ON room_participants
FOR EACH ROW
EXECUTE FUNCTION update_participant_timestamp();

-- =====================
-- PART 2: Turn-Based Turnuva modu için handle_turn_timeout'a missed_turns mantığı eklenmesi
-- 3 defa boş geçen (timeout) oyuncu oyundan atılır
-- =====================
DROP FUNCTION IF EXISTS handle_turn_timeout(UUID, UUID);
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
  v_missed INT;

  -- Smart Skip variables
  v_turn_order_json JSONB;
  v_max_players INT;
  v_loop_count INT;
  v_next_turn_index INT;
  v_next_player_id UUID;
  v_next_player_status participant_status;
  v_active_count INT;
  v_survivor_id UUID;
BEGIN
  -- 1. Odayı kilitle ve al
  SELECT * INTO v_room FROM rooms WHERE id = p_room_id FOR UPDATE;
  
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Room not found');
  END IF;

  IF v_room.status != 'playing' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Room is not playing');
  END IF;

  v_config := v_room.config;
  v_game_state := COALESCE(v_room.game_state, '{"guesses": [], "results": [], "currentWordIndex": 0}'::jsonb);
  v_turn_order := ARRAY(SELECT jsonb_array_elements_text(v_config->'turnOrder')::UUID);
  v_current_turn := (v_config->>'currentTurn')::INT;
  
  -- 2. Sıra kontrolü
  IF array_length(v_turn_order, 1) > 0 THEN
      v_current_player := v_turn_order[(v_current_turn % array_length(v_turn_order, 1)) + 1];
      IF v_current_player != p_user_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'Not your turn');
      END IF;
  END IF;

  -- 3. Missed turns sayacını artır
  UPDATE room_participants 
  SET missed_turns = COALESCE(missed_turns, 0) + 1
  WHERE room_id = p_room_id AND user_id = p_user_id
  RETURNING missed_turns INTO v_missed;

  -- 4. 3 defa boş geçtiyse (3 ??? gönderildiyse) → oyundan at!
  IF v_missed >= 3 THEN
    UPDATE room_participants 
    SET status = 'left'
    WHERE room_id = p_room_id AND user_id = p_user_id;

    -- Kalan aktif oyuncu sayısını kontrol et
    SELECT COUNT(*) INTO v_active_count
    FROM room_participants
    WHERE room_id = p_room_id 
    AND status IN ('active', 'playing', 'ready');

    -- Tek kişi kaldıysa → Last Man Standing, oyunu bitir
    IF v_active_count = 1 THEN
      SELECT user_id INTO v_survivor_id
      FROM room_participants
      WHERE room_id = p_room_id 
      AND status IN ('active', 'playing', 'ready')
      LIMIT 1;

      -- Survivor bonus
      UPDATE room_participants
      SET score = COALESCE(score, 0) + 500
      WHERE room_id = p_room_id AND user_id = v_survivor_id;

      -- Oyunu bitir
      UPDATE rooms SET
        status = 'finished',
        game_state = jsonb_set(
          v_game_state,
          '{lastWin}',
          jsonb_build_object(
            'userId', v_survivor_id,
            'word', 'AFK ATAN',
            'score', 500,
            'type', 'survivor',
            'timestamp', EXTRACT(EPOCH FROM NOW()) * 1000
          )
        )
      WHERE id = p_room_id;

      RETURN jsonb_build_object('success', true, 'action', 'game_finished', 'reason', 'last_man_standing');
    ELSIF v_active_count = 0 THEN
      -- Herkes gitti
      UPDATE rooms SET status = 'finished' WHERE id = p_room_id;
      RETURN jsonb_build_object('success', true, 'action', 'game_finished', 'reason', 'all_left');
    END IF;

    -- Oyun devam ediyor (2+ kişi kaldı), sırayı atla
  END IF;

  -- 5. Kelime uzunluğunu al
  v_word_length := length((v_room.game_words[(v_game_state->>'currentWordIndex')::INT + 1]));
  
  -- 6. Timeout sonucu oluştur (tüm harfler 'invalid')
  v_timeout_result := (
    SELECT jsonb_agg(
      jsonb_build_object(
        'letter', '?',
        'status', 'invalid'
      )
    )
    FROM generate_series(1, v_word_length)
  );

  -- 7. Game State güncelle (Timeout tahminini ekle)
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

  -- 8. SMART TURN ADVANCEMENT (Skip inactive/left players)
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

  -- 9. Sırayı ilerlet ve turnStartTime'ı güncelle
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

  -- 10. NOT FORCING NEXT WORD ON 6 GUESSES
  -- In turn-based mode, players should be able to continue beyond 6 guesses
  -- The word only ends when someone finds it (handled in submit_turn_guess)
  -- or we could add a much larger limit if needed.

  RETURN jsonb_build_object('success', true, 'action', 'turn_switched', 'missed_turns', v_missed);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION handle_turn_timeout(UUID, UUID) TO postgres, anon, authenticated, service_role;

-- =====================
-- PART 3: Turn-Based Turnuva - hamle yapıldığında missed_turns sıfırlama
-- =====================
CREATE OR REPLACE FUNCTION reset_room_missed_turns_on_guess()
RETURNS TRIGGER AS $$
BEGIN
  -- rooms tablosundaki game_state.guesses değiştiğinde (yeni tahmin eklendiğinde)
  -- İlgili oyuncunun missed_turns'unu sıfırla
  -- Not: Bu trigger submit_turn_guess RPC'si aracılığıyla dolaylı olarak tetiklenir
  -- submit_turn_guess zaten doğru oyuncuyu bildiği için
  -- bunu doğrudan submit_turn_guess içinde yapmak daha güvenli
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- =====================
-- PART 4: Word Race modunda 120sn oynamayan oyuncuları atan fonksiyon
-- Bu fonksiyon client tarafından periyodik olarak çağrılır
-- =====================
CREATE OR REPLACE FUNCTION kick_afk_wordrace_players(p_room_id UUID)
RETURNS JSONB AS $$
DECLARE
  v_room RECORD;
  v_kicked_count INT := 0;
  v_active_count INT;
  v_survivor_id UUID;
  v_duration INT;
BEGIN
  -- Odayı al
  SELECT * INTO v_room FROM rooms WHERE id = p_room_id;
  
  IF NOT FOUND OR v_room.status != 'playing' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Room not playing');
  END IF;

  -- Süreyi al (config'den, varsayılan 60sn)
  v_duration := COALESCE((v_room.config->>'duration')::INT, 60);

  -- 3 * duration saniyedir (en az 180sn) güncelleme yapmamış aktif oyuncuları bul ve at
  -- Oyuncuların haksız yere atılmaması için süreyi biraz daha esnetiyoruz
  UPDATE room_participants
  SET status = 'left', missed_turns = COALESCE(missed_turns, 0) + 2
  WHERE room_id = p_room_id
    AND status IN ('active', 'playing', 'ready')
    AND updated_at < (NOW() - (GREATEST(v_duration * 3, 180) * INTERVAL '1 second'))
  ;
  GET DIAGNOSTICS v_kicked_count = ROW_COUNT;

  IF v_kicked_count = 0 THEN
    RETURN jsonb_build_object('success', true, 'kicked', 0);
  END IF;

  -- Kalan aktif oyuncu sayısı
  SELECT COUNT(*) INTO v_active_count
  FROM room_participants
  WHERE room_id = p_room_id
  AND status IN ('active', 'playing', 'ready', 'finished');

  -- Tek kişi kaldıysa survivor yap
  IF v_active_count = 1 THEN
    SELECT user_id INTO v_survivor_id
    FROM room_participants
    WHERE room_id = p_room_id 
    AND status IN ('active', 'playing', 'ready', 'finished')
    LIMIT 1;

    UPDATE room_participants
    SET score = COALESCE(score, 0) + 500
    WHERE room_id = p_room_id AND user_id = v_survivor_id;

    UPDATE rooms SET
      status = 'finished',
      game_state = jsonb_set(
        COALESCE(v_room.game_state, '{}'::jsonb),
        '{lastWin}',
        jsonb_build_object(
          'userId', v_survivor_id,
          'word', 'AFK ATAN',
          'score', 500,
          'type', 'survivor',
          'timestamp', EXTRACT(EPOCH FROM NOW()) * 1000
        )
      )
    WHERE id = p_room_id;

    RETURN jsonb_build_object('success', true, 'kicked', v_kicked_count, 'action', 'game_finished');
  ELSIF v_active_count = 0 THEN
    UPDATE rooms SET status = 'finished' WHERE id = p_room_id;
    RETURN jsonb_build_object('success', true, 'kicked', v_kicked_count, 'action', 'all_left');
  END IF;

  RETURN jsonb_build_object('success', true, 'kicked', v_kicked_count);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION kick_afk_wordrace_players(UUID) TO postgres, anon, authenticated, service_role;

-- =====================
-- PART 5: submit_turn_guess içinde missed_turns sıfırlama
-- Bu kısım submit_turn_guess fonksiyonuna reset eklenmeli 
-- Bunun yerine ayrı bir wrapper kullanabiliriz
-- =====================
CREATE OR REPLACE FUNCTION reset_missed_turns_for_room(p_room_id UUID, p_user_id UUID)
RETURNS VOID AS $$
BEGIN
  UPDATE room_participants 
  SET missed_turns = 0
  WHERE room_id = p_room_id AND user_id = p_user_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION reset_missed_turns_for_room(UUID, UUID) TO postgres, anon, authenticated, service_role;

-- =====================
-- PART 6: Heartbeat (Ping) - Sadece aktifliği günceller, missed_turns'e dokunmaz
-- =====================
CREATE OR REPLACE FUNCTION ping_room_participant(p_room_id UUID, p_user_id UUID)
RETURNS VOID AS $$
BEGIN
  UPDATE room_participants 
  SET updated_at = NOW()
  WHERE room_id = p_room_id AND user_id = p_user_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION ping_room_participant(UUID, UUID) TO postgres, anon, authenticated, service_role;
