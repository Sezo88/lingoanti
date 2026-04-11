-- ==========================================
-- Rasgele Eşleşme Kuyruğu - 24 Saat Temizlik
-- Güncelleme atmadan Supabase SQL Editor'den çalıştırılabilir.
-- ==========================================

-- 24 saatten eski kuyruk kayıtlarını temizleyen ve kalp iade eden fonksiyon
CREATE OR REPLACE FUNCTION cleanup_matchmaking_queue()
RETURNS INT AS $$
DECLARE
    v_deleted_count INT;
BEGIN
    -- 1. Önce 24 saatten eski kullanıcılara kalp iade et
    UPDATE user_currency
    SET hearts = hearts + 1
    WHERE user_id IN (
        SELECT user_id FROM matchmaking_queue
        WHERE created_at < NOW() - INTERVAL '24 hours'
    );

    -- 2. Sonra 24 saatten eski kayıtları sil
    DELETE FROM matchmaking_queue
    WHERE created_at < NOW() - INTERVAL '24 hours';

    GET DIAGNOSTICS v_deleted_count = ROW_COUNT;

    RETURN v_deleted_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Fonksiyona yetki ver
GRANT EXECUTE ON FUNCTION cleanup_matchmaking_queue() TO postgres, anon, authenticated, service_role;

-- pg_cron ile saatlik otomatik temizlik
-- (Supabase Dashboard > Database > Extensions > pg_cron aktif olmalı)
-- Her saat başı çalışır, 24 saatten eski kuyruk kayıtlarını temizler
SELECT cron.schedule(
    'cleanup-matchmaking-queue',
    '0 * * * *',
    'SELECT cleanup_matchmaking_queue();'
);
