import { createClient } from '@supabase/supabase-js'
import * as path from 'path'
import { config } from 'dotenv'

// .env.local dosyasını yükle
config({ path: path.join(process.cwd(), '.env.local') })

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY

if (!supabaseUrl || !supabaseAnonKey) {
    console.error('❌ Supabase bilgileri .env.local içinde bulunamadı!')
    process.exit(1)
}

// Komut satırından şifreyi al: npx tsx test-db-pass.ts SIFRENIZ
const testPassword = process.argv[2]

if (!testPassword) {
    console.log('Kullanım: npx tsx test-db-pass.ts SIFRENIZ')
    process.exit(0)
}

async function testConnection() {
    console.log(`🔍 Test ediliyor: ${supabaseUrl}`)
    console.log('📡 Veritabanına bağlanmaya çalışılıyor...')

    // NOT: Supabase-js şifre ile direkt DB bağlantısı yapmaz (REST API kullanır).
    // Ancak auth.signInWithPassword kullanarak DB'ye bir istek atabiliriz 
    // veya RPC ile şifre gerektiren bir işlem taklit edebiliriz.
    // ŞİFREYİ DOĞRULAMANIN EN GARANTİ YOLU: psql'den vazgeçip pg_dump'ı denemek.

    console.log('\n--- BİLGİ ---')
    console.log('HTTPS tabanlı kütüphaneler DB şifresini sormaz.')
    console.log('Şifreni denemek için en iyi yol doğrudan bir yedekleme (pg_dump) denemesidir.')
    console.log('Eğer şifre yanlışsa anında hata verir.\n')
}

testConnection()
