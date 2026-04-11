-- ==========================================
-- MATCH HISTORY AUTO-CLEANUP
-- Prevents database bloat by deleting records older than 400 days
-- (Keeps enough data for Yearly Leaderboard)
-- ==========================================

CREATE OR REPLACE FUNCTION cleanup_old_match_history()
RETURNS TRIGGER AS $$
BEGIN
    -- 400 günden (~13 ay) eski maç geçmişlerini sil
    -- Bu sayede Yıllık (Yearly) tablo bozulmaz ama veritabanı şişmez
    DELETE FROM user_match_history 
    WHERE created_at < NOW() - INTERVAL '400 days';

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Tabloya her veri eklendiğinde temizliği tetikle
DROP TRIGGER IF EXISTS trigger_cleanup_match_history ON user_match_history;
CREATE TRIGGER trigger_cleanup_match_history
    AFTER INSERT ON user_match_history
    FOR EACH STATEMENT
    EXECUTE FUNCTION cleanup_old_match_history();
