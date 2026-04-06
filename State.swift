import UIKit
import AudioToolbox

class HapticManager {
    static let shared = HapticManager()
    
    private var timer: Timer?
    private var currentInterval: TimeInterval = 3.0
    private var isCurrentlyFound = false
    
    // Generatori pre-istanziati
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    
    private var currentStyle: UIImpactFeedbackGenerator.FeedbackStyle = .soft
    
    func updateVibration(distanceScore: Double) {
        // 1. STATO TROVATO (<= 40)
        if distanceScore <= 40 {
            if !isCurrentlyFound {
                stopTimersOnly()
                AudioServicesPlaySystemSound(1322) // Suono vittoria
                isCurrentlyFound = true
                
                // Vibrazione fissa e velocissima per la cattura
                timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    self?.heavy.impactOccurred()
                }
                timer?.fire()
            }
            return
        }
        
        isCurrentlyFound = false
        
        // 2. CALCOLO GRADUALE DELL'INTERVALLO (Onda fluida da Acqua a Fuoco)
        // Limitiamo il punteggio tra 40 (Fuoco massimo) e 150 (Ghiaccio profondo)
        let clampedScore = max(41, min(150, distanceScore))
        
        // Normalizziamo il valore da 0.0 (vicinissimo) a 1.0 (lontanissimo)
        let normalized = (clampedScore - 40) / 110.0
        
        // Intervallo: da 0.15 secondi (frenetico) a 2.5 secondi (calmo)
        let newInterval = 0.15 + (normalized * 2.35)
        
        // 3. SELEZIONE DELL'INTENSITÀ DEL TOCCO
        if distanceScore <= 55 {
            currentStyle = .heavy
            heavy.prepare()
        } else if distanceScore <= 69 {
            currentStyle = .medium
            medium.prepare()
        } else if distanceScore <= 100 {
            currentStyle = .light
            light.prepare()
        } else {
            currentStyle = .soft
            soft.prepare()
        }
        
        // 4. AGGIORNAMENTO DEL TIMER
        // Se l'intervallo cambia di una quantità percettibile (es. > 10%), riavviamo il timer
        // Questo garantisce una transizione super fluida senza balbettii
        if abs(currentInterval - newInterval) > 0.15 || timer == nil {
            currentInterval = newInterval
            stopTimersOnly()
            
            timer = Timer.scheduledTimer(withTimeInterval: currentInterval, repeats: true) { [weak self] _ in
                self?.triggerCurrentHaptic()
            }
            timer?.fire()
        }
    }
    
    private func triggerCurrentHaptic() {
        switch currentStyle {
        case .heavy:
            heavy.impactOccurred()
        case .medium:
            medium.impactOccurred()
            AudioServicesPlaySystemSound(1103) // Ping leggero da Warm in poi
        case .light:
            light.impactOccurred()
            AudioServicesPlaySystemSound(1103)
        default:
            soft.impactOccurred()
        }
    }
    
    private func stopTimersOnly() {
        timer?.invalidate()
        timer = nil
    }
    
    func stopVibration() {
        stopTimersOnly()
        isCurrentlyFound = false
    }
}
