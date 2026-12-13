# frozen_string_literal: true

# Vidéo des consignes de sécurité déchiffrée, gardée en mémoire du processus quelques minutes (KIO-12, G5 du 13/11,
# LOW 2) : Safari demande une vidéo par plusieurs plages d'octets ; sans cache, chaque plage relisait et déchiffrait
# tout le fichier (30 Mo). Clé = empreinte du fichier (une nouvelle vidéo n'est jamais servie depuis l'ancienne),
# deux vidéos au plus, 10 minutes. La vidéo n'est pas une donnée personnelle. Lecture et déchiffrement HORS du verrou
# (revue sécurité du 13/11, remarque de charge) : le verrou ne garde que la table ; une tablette qui attend une autre
# vidéo n'attend plus un déchiffrement de 30 Mo. Un seul déchiffrement en cours PAR VIDÉO (revue 2bf648d, LOW) : à cache
# froid, les lectures simultanées de la même vidéo attendent la première au lieu de la déchiffrer chacune.
module SafetyVideoCache
  TTL = 10.minutes
  ENTRIES_MAX = 2
  @entries = {}
  @loading = {}
  @lock = Mutex.new

  module_function

  def fetch(blob, now: Time.current)
    key = blob.checksum
    cached = @lock.synchronize do
      @entries.delete_if { |_, (_, expires)| expires <= now }
      @entries[key]&.first
    end
    return cached if cached

    loader = @lock.synchronize { @loading[key] ||= Mutex.new }
    loader.synchronize do
      ready = @lock.synchronize { @entries[key]&.first } # déchiffrée par la lecture qu'on attendait
      next ready if ready

      data = blob.download
      @lock.synchronize do
        @entries.delete(@entries.keys.first) while @entries.size >= ENTRIES_MAX
        @entries[key] = [ data, now + TTL ]
        data
      end
    end
  ensure
    @lock.synchronize { @loading.delete(key) if loader && !loader.locked? }
  end

  def clear!
    @lock.synchronize do
      @entries.clear
      @loading.clear
    end
  end
end
