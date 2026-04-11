-- ==========================================
-- TIE REWARD SYSTEM (Beraberlik Ödül Sistemi)
-- Updates award_room_rewards to give same rewards for same scores
-- ==========================================

CREATE OR REPLACE FUNCTION award_room_rewards(p_room_id UUID)
RETURNS VOID AS $$
DECLARE
  v_room rooms%ROWTYPE;
  v_participant RECORD;
  v_rank_counter INT := 0;      -- Toplam kaçıncı oyuncuda olduğumuz
  v_actual_rank INT := 0;       -- Beraberliği hesaba katan gerçek derece
  v_last_score INT := -1;       -- Bir önceki oyuncunun puanı
  v_lp_award INT;
  v_score_award INT;
  v_mode TEXT;
BEGIN
  -- 1. Odayı al
  SELECT * INTO v_room FROM rooms WHERE id = p_room_id;
  
  -- 2. Doğrulama
  IF NOT FOUND THEN RETURN; END IF;
  IF v_room.status = 'finished' THEN RETURN; END IF;

  v_mode := v_room.game_mode;
  IF v_mode IS NULL THEN v_mode := 'arena'; END IF;

  -- 3. Odayı bitti olarak işaretle
  UPDATE rooms SET status = 'finished', ended_at = NOW() WHERE id = p_room_id;

  -- 4. Katılımcıları puan sırasına göre dön (Aynı puanda olanlar bitirme süresine bakılmaksızın aynı dereceyi alacak)
  FOR v_participant IN 
    SELECT * FROM room_participants 
    WHERE room_id = p_room_id AND status != 'left'
    ORDER BY score DESC, finished_at ASC NULLS LAST
  LOOP
    v_rank_counter := v_rank_counter + 1;
    
    -- EĞER PUAN FARKLIYSA DERECEYİ GÜNCELLE
    -- Eğer iki kişi 500 puanla 1. ise, ikisi de 1. rankında kalır.
    -- Bir sonraki kişi (diyelim 400 puan) 3. rankını alır.
    IF v_participant.score != v_last_score THEN
        v_actual_rank := v_rank_counter;
        v_last_score := v_participant.score;
    END IF;
    
    -- Ödül hesaplama (v_actual_rank kullanılarak)
    IF v_actual_rank = 1 THEN 
        v_lp_award := 50; v_score_award := 100;
    ELSIF v_actual_rank = 2 THEN 
        v_lp_award := 25; v_score_award := 50;
    ELSIF v_actual_rank = 3 THEN 
        v_lp_award := 10; v_score_award := 25;
    ELSE 
        v_lp_award := 5; v_score_award := 10;
    END IF;

    -- 5. Kullanıcı istatistiklerini ve ödüllerini güncelle
    UPDATE users SET
        lp = lp + v_lp_award,
        -- Toplam Skor = Mevcut Skor + Bonus Skor
        total_score = total_score + v_participant.score + v_score_award, 
        
        total_games = total_games + 1,
        total_wins = total_wins + (CASE WHEN v_actual_rank = 1 THEN 1 ELSE 0 END),
        
        -- Turnuva İstatistikleri
        tournament_total_games = tournament_total_games + (CASE WHEN v_mode = 'tournament' THEN 1 ELSE 0 END),
        tournament_wins = tournament_wins + (CASE WHEN v_mode = 'tournament' AND v_actual_rank = 1 THEN 1 ELSE 0 END),
        tournament_2nd = tournament_2nd + (CASE WHEN v_mode = 'tournament' AND v_actual_rank = 2 THEN 1 ELSE 0 END),
        tournament_3rd = tournament_3rd + (CASE WHEN v_mode = 'tournament' AND v_actual_rank = 3 THEN 1 ELSE 0 END),
        
        -- Arena İstatistikleri
        arena_total_games = arena_total_games + (CASE WHEN v_mode = 'arena' THEN 1 ELSE 0 END),
        arena_wins = arena_wins + (CASE WHEN v_mode = 'arena' AND v_actual_rank = 1 THEN 1 ELSE 0 END),
        
        -- Turn-Based İstatistikleri
        turn_based_total_games = turn_based_total_games + (CASE WHEN v_mode = 'turn_based' THEN 1 ELSE 0 END),
        turn_based_wins = turn_based_wins + (CASE WHEN v_mode = 'turn_based' AND v_actual_rank = 1 THEN 1 ELSE 0 END)
    WHERE id = v_participant.user_id;

  END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION award_room_rewards(UUID) TO postgres, anon, authenticated, service_role;
