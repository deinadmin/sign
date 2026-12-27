//
//  Storage+Certificate.swift
//  Feather
//
//  Created by samara on 16.04.2025.
//

import CoreData
import UIKit.UIImpactFeedbackGenerator
import ZsignSwift

// MARK: - Class extension: certificate
extension Storage {
	func addCertificate(
		uuid: String,
		password: String? = nil,
		nickname: String? = nil,
		ppq: Bool = false,
		expiration: Date,
		haptic: Bool = true,
		completion: @escaping (Error?) -> Void
	) {
		// The certificate list on screen uses the same context, so this has to be on the main thread.
		DispatchQueue.main.async { [self] in
			// The selection is a position in the list, and the new certificate goes to the top.
			if let selected = selectedCertificate, !selected.revoked, (selected.expiration ?? .distantFuture) > Date() {
				_selectedIndex += 1
			} else {
				_selectedIndex = 0
			}
			
			let new = CertificatePair(context: context)
			new.uuid = uuid
			new.date = Date()
			new.password = password
			new.ppQCheck = ppq
			new.expiration = expiration
			new.nickname = nickname
			
			saveContext()
			selectFittingCertificate()
			if haptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
			completion(nil)
		}
	}
    
	/// Asks Apple about the certificate. The status is 0 for valid, 1 for revoked, and 2 if there was no answer.
	func revokagedCertificate(for cert: CertificatePair, completion: @escaping (Int32) -> Void = { _ in }) {
		guard !cert.revoked else { return completion(1) }
        Zsign.checkRevokage(
            provisionPath: Storage.shared.getFile(.provision, from: cert)?.path ?? "",
            p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
            p12Password: cert.password ?? ""
        ) { (status, _, _) in
            DispatchQueue.main.async {
                if status == 1 {
                    cert.revoked = true
                    Storage.shared.saveContext()
                    Storage.shared.selectFittingCertificate()
                }
                completion(status)
            }
        }
    }
    
    func getProvisionFileDecoded(for cert: CertificatePair) -> Certificate? {
        guard let url = getFile(.provision, from: cert) else {
            return nil
        }
        
        let read = CertificateReader(url)
        return read.decoded
    }
    
	func deleteCertificate(for cert: CertificatePair) {
		let index = certificates.firstIndex(of: cert)
		
		do {
			if cert.p12Data == nil && cert.provisionData == nil {
				if let url = getUuidDirectory(for: cert) {
					try FileManager.default.removeItem(at: url)
				}
			}
			context.delete(cert)
			saveContext()
			
			// Keep the same certificate selected, or go back to the newest one.
			if let index {
				if index < _selectedIndex {
					_selectedIndex -= 1
				} else if index == _selectedIndex {
					_selectedIndex = 0
				}
			}
			selectFittingCertificate()
		} catch {
			print(error)
		}
	}
		
	// MARK: Selection
	
	private var _selectedIndex: Int {
		get { UserDefaults.standard.integer(forKey: "sign.selectedCert") }
		set { UserDefaults.standard.set(newValue, forKey: "sign.selectedCert") }
	}
	
	/// All certificates in the order of the list, the newest first.
	var certificates: [CertificatePair] {
		let request = CertificatePair.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)]
		return (try? context.fetch(request)) ?? []
	}
	
	/// The certificate new apps are signed with.
	var selectedCertificate: CertificatePair? {
		let all = certificates
		return all.indices.contains(_selectedIndex) ? all[_selectedIndex] : nil
	}
	
	/// Selects a certificate that works on this device, unless the selected one does. Changes nothing if there is none.
	func selectFittingCertificate() {
		let trust = CertificateTrust.shared
		if let selected = selectedCertificate, !trust.status(of: selected).isBad, trust.fits(selected) != false { return }
		if let index = certificates.firstIndex(where: { !trust.status(of: $0).isBad && trust.fits($0) == true }) {
			_selectedIndex = index
		}
	}
	
	enum FileRequest: String {
		case certificate = "p12"
		case provision = "mobileprovision"
	}
	
	func getFile(_ type: FileRequest, from cert: CertificatePair) -> URL? {
		guard let url = getUuidDirectory(for: cert) else {
			return nil
		}
		
		return FileManager.default.getPath(in: url, for: type.rawValue)
	}
	
	func getUuidDirectory(for cert: CertificatePair) -> URL? {
		guard let uuid = cert.uuid else {
			return nil
		}
		
		return FileManager.default.certificates(uuid)
	}
}
