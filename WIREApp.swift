import Foundation
import CoreBluetooth
import Combine

class BluetoothManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralManagerDelegate {
    
    @Published var distanceScore: Double = 250.0
    @Published var isBluetoothOn = false
    
    @Published var seekerReady: Bool = false
    @Published var gameDuration: Int = -1
    @Published var totalHints: Int = 0
    
    @Published var receivedHint: String = ""
    @Published var forceGameOver: Bool = false
    @Published var forceTimeOut: Bool = false
    
    private var centralManager: CBCentralManager!
    private var peripheralManager: CBPeripheralManager!
    
    private let gameServiceUUID = CBUUID(string: "FF01")
    private let endServiceUUID  = CBUUID(string: "FF02")
    private let timeServiceUUID = CBUUID(string: "FF03")
    
    private var values: [Int] = []
    private var currentState: Stato = .ignoto
    private var rssiReadings: [Double] = []
    
    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: nil)
        peripheralManager = CBPeripheralManager(delegate: self, queue: nil)
    }
    
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            isBluetoothOn = true
            startScanning()
        } else {
            isBluetoothOn = false
        }
    }
    
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        
        let signalStrength = Double(truncating: RSSI)
        if signalStrength > 0 { return }
        
        var isOurDevice = false
        
        // 1. CONTROLLO PASS VIP (Game Over istantaneo)
        if let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            if services.contains(endServiceUUID) {
                DispatchQueue.main.async { self.forceGameOver = true }
                return
            }
            if services.contains(timeServiceUUID) {
                DispatchQueue.main.async { self.forceTimeOut = true }
                return
            }
            if services.contains(gameServiceUUID) {
                isOurDevice = true
            }
        }
        
        // 2. LETTURA INFALLIBILE (Decodifica dei messaggi)
        if let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String {
            if localName.hasPrefix("W:") {
                isOurDevice = true
                let cleanName = String(localName.dropFirst(2))
                
                if cleanName == "RDY" {
                    DispatchQueue.main.async { self.seekerReady = true }
                }
                else if cleanName.hasPrefix("GO:") {
                    let parts = cleanName.split(separator: ":")
                    if parts.count == 2, let duration = Int(parts[1]) {
                        DispatchQueue.main.async { self.gameDuration = duration }
                    }
                }
                else if cleanName == "END" {
                    DispatchQueue.main.async { self.forceGameOver = true }
                }
                else if cleanName == "TIME" {
                    DispatchQueue.main.async { self.forceTimeOut = true }
                }
                else if cleanName.hasPrefix("H:") {
                    DispatchQueue.main.async {
                        if self.receivedHint != cleanName {
                            self.receivedHint = cleanName
                        }
                    }
                }
            }
        }
        
        // 3. AGGIORNAMENTO RADAR (Filtro e Valore Continuo per UI/Haptic)
        if isOurDevice {
            rssiReadings.append(signalStrength)
            if rssiReadings.count > 8 { rssiReadings.removeFirst() }
            
            var averageRSSI: Double
            if rssiReadings.count >= 4 {
                let sorted = rssiReadings.sorted()
                let trimmed = sorted.dropFirst().dropLast() // Elimina sbalzi finti
                averageRSSI = trimmed.reduce(0, +) / Double(trimmed.count)
            } else {
                averageRSSI = rssiReadings.reduce(0, +) / Double(rssiReadings.count)
            }
            
            let positiveRSSI = Int(averageRSSI * -1.0)
            
            // Aggiorna lo stato logico (Isteresi)
            UpdateState(positiveRSSI)
            print(averageRSSI)
            
            // Applica il filtro fluidificante
            let filteredScore = filter(positiveRSSI)
            
            DispatchQueue.main.async {
                // IL SEGRETO È QUI: Passiamo il valore continuo, non quello "a scatti"!
                self.distanceScore = filteredScore
            }
        }
    }
    
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {}
    
    func broadcastSeekerReady() {
        guard peripheralManager.state == .poweredOn else { return }
        peripheralManager.stopAdvertising()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.peripheralManager.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [self.gameServiceUUID],
                CBAdvertisementDataLocalNameKey: "W:RDY"
            ])
        }
    }
    
    func broadcastHiderReady(durationInSeconds: Int) {
        guard peripheralManager.state == .poweredOn else { return }
        peripheralManager.stopAdvertising()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.peripheralManager.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [self.gameServiceUUID],
                CBAdvertisementDataLocalNameKey: "W:GO:\(durationInSeconds)"
            ])
        }
    }
    
    func broadcastHint(index: Int, hint: String) {
        guard peripheralManager.state == .poweredOn else { return }
        peripheralManager.stopAdvertising()
        let shortHint = String(hint.prefix(15))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.peripheralManager.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [self.gameServiceUUID],
                CBAdvertisementDataLocalNameKey: "W:H:\(index):\(shortHint)"
            ])
        }
    }
    
    func broadcastGameOver() {
        guard peripheralManager.state == .poweredOn else { return }
        peripheralManager.stopAdvertising()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.peripheralManager.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [self.endServiceUUID],
                CBAdvertisementDataLocalNameKey: "W:END"
            ])
        }
    }
    
    func broadcastTimeOut() {
        guard peripheralManager.state == .poweredOn else { return }
        peripheralManager.stopAdvertising()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.peripheralManager.startAdvertising([
                CBAdvertisementDataServiceUUIDsKey: [self.timeServiceUUID],
                CBAdvertisementDataLocalNameKey: "W:TIME"
            ])
        }
    }
    
    func startScanning() {
        if centralManager.state == .poweredOn {
            centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
    }
    
    func filter(_ new: Int) -> Double {
        values.append(new)
        if values.count > 50 {
            values.removeFirst()
        }
        return Double(values.reduce(0, +) / values.count)
    }
    
    func stopInteractions() {
        centralManager.stopScan()
        peripheralManager.stopAdvertising()
        
        DispatchQueue.main.async {
            self.receivedHint = ""
            self.seekerReady = false
            self.gameDuration = -1
            self.totalHints = 0
            self.forceGameOver = false
            self.forceTimeOut = false
            self.distanceScore = 250.0
            self.rssiReadings.removeAll()
            
            self.currentState = .ignoto
            self.values.removeAll()
        }
    }
    
    func UpdateState(_ valore: Int) {
        // La logica personalizzata che avevi scritto tu
        switch currentState {
        case .ignoto:
            if valore <= 35  {
                currentState = .trovato
            } else if valore <= 45 {
                currentState = .fuoco
            } else if valore <= 69 {
                currentState = .fuochino
            } else if valore <= 79 {
                currentState = .acqua
            }else {
                currentState = .ice
            }
            
            case .ice:
            if valore <= 79{
                currentState = .acqua
            }
        case .acqua:
            if valore <= 69 {
                currentState = .fuochino
            }else if valore >= 89 {
                currentState = .ice
            }
        case .fuochino:
            if valore <= 45 {
                currentState = .fuoco
            } else if valore >= 79 {
                currentState = .acqua
            }
        case .fuoco:
            if valore <= 35 {
                currentState = .trovato
            } else if valore >= 55 {
                currentState = .fuochino
            }
        case .trovato:
            break
        }
    }
}
