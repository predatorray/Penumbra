import CoreLocation
import ImageIO

/// The way from ImageIO's dictionaries to `PhotoDetails` and back.
extension PhotoDetails {
    init(metadata: [CFString: Any]) {
        self.init()
        let exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = metadata[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        func text(_ value: Any?) -> DetailValue? {
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
                  !text.isEmpty else { return nil }
            return .text(text)
        }
        /// Lenses with no contacts leave zeros, which mean "unknown".
        func number(_ value: Any?) -> DetailValue? {
            guard let number = (value as? NSNumber)?.doubleValue, number >= 0.000_001, number <= 10_000_000 else { return nil }
            return .number(number)
        }

        self[.taken] = (exif[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(CameraClock.date).map(DetailValue.date)
        self[.make] = text(tiff[kCGImagePropertyTIFFMake])
        self[.model] = text(tiff[kCGImagePropertyTIFFModel])
        self[.lens] = text(exif[kCGImagePropertyExifLensModel])
        self[.aperture] = number(exif[kCGImagePropertyExifFNumber])
        self[.shutter] = number(exif[kCGImagePropertyExifExposureTime])
        self[.iso] = number((exif[kCGImagePropertyExifISOSpeedRatings] as? [Any])?.first)
        self[.focalLength] = number(exif[kCGImagePropertyExifFocalLength])
        self[.focalLength35] = number(exif[kCGImagePropertyExifFocalLenIn35mmFilm])
        self[.caption] = text(tiff[kCGImagePropertyTIFFImageDescription])
        self[.artist] = text(tiff[kCGImagePropertyTIFFArtist])
        self[.copyright] = text(tiff[kCGImagePropertyTIFFCopyright])

        if let latitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
           let longitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue {
            let isSouth = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S"
            let isWest = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W"
            self[.place] = GeoPoint(latitude: isSouth ? -abs(latitude) : latitude,
                                    longitude: isWest ? -abs(longitude) : longitude).map(DetailValue.place)
        }
    }
}

extension DetailsEdit {
    /// Writes the changed fields over the file's own, and drops whatever else in there would contradict them.
    func applied(to metadata: [CFString: Any]) -> [CFString: Any] {
        guard !isEmpty else { return metadata }
        var exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var tiff = metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        var aux = metadata[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        var gps = metadata[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let original = PhotoDetails(metadata: metadata)

        for field in fields {
            let value = value(field, in: original)
            var text: String?, number: Double?
            switch value {
            case .text(let new): text = new
            case .number(let new): number = new
            case .date(let new): text = CameraClock.text(new)
            case .place, nil: break
            }
            switch field {
            case .taken:
                exif[kCGImagePropertyExifDateTimeOriginal] = text
                exif[kCGImagePropertyExifDateTimeDigitized] = text
                tiff[kCGImagePropertyTIFFDateTime] = text
                // Parts of a second belong to the old reading, and so does the satellites' own clock.
                for key in [kCGImagePropertyExifSubsecTime, kCGImagePropertyExifSubsecTimeOriginal, kCGImagePropertyExifSubsecTimeDigitized] {
                    exif[key] = nil
                }
                gps[kCGImagePropertyGPSDateStamp] = nil
                gps[kCGImagePropertyGPSTimeStamp] = nil
                if text == nil {
                    for key in [kCGImagePropertyExifOffsetTime, kCGImagePropertyExifOffsetTimeOriginal, kCGImagePropertyExifOffsetTimeDigitized] {
                        exif[key] = nil
                    }
                }
            case .make: tiff[kCGImagePropertyTIFFMake] = text
            case .model: tiff[kCGImagePropertyTIFFModel] = text
            case .lens:
                exif[kCGImagePropertyExifLensModel] = text
                for key in [kCGImagePropertyExifLensMake, kCGImagePropertyExifLensSerialNumber, kCGImagePropertyExifLensSpecification] {
                    exif[key] = nil
                }
                for key in [kCGImagePropertyExifAuxLensModel, kCGImagePropertyExifAuxLensInfo, kCGImagePropertyExifAuxLensID, kCGImagePropertyExifAuxLensSerialNumber] {
                    aux[key] = nil
                }
            case .aperture:
                exif[kCGImagePropertyExifFNumber] = number
                exif[kCGImagePropertyExifApertureValue] = nil
            case .shutter:
                exif[kCGImagePropertyExifExposureTime] = number
                exif[kCGImagePropertyExifShutterSpeedValue] = nil
            case .iso:
                exif[kCGImagePropertyExifISOSpeedRatings] = number.map { [Int($0)] }
                for key in [kCGImagePropertyExifSensitivityType, kCGImagePropertyExifStandardOutputSensitivity,
                            kCGImagePropertyExifRecommendedExposureIndex, kCGImagePropertyExifISOSpeed] {
                    exif[key] = nil
                }
            case .focalLength: exif[kCGImagePropertyExifFocalLength] = number
            case .focalLength35: exif[kCGImagePropertyExifFocalLenIn35mmFilm] = number.map { Int($0) }
            case .caption: tiff[kCGImagePropertyTIFFImageDescription] = text
            case .artist: tiff[kCGImagePropertyTIFFArtist] = text
            case .copyright: tiff[kCGImagePropertyTIFFCopyright] = text
            case .place:
                // Altitude, heading and accuracy were measured at the old place.
                gps = [:]
                guard case .place(let place) = value else { break }
                gps[kCGImagePropertyGPSLatitude] = abs(place.latitude)
                gps[kCGImagePropertyGPSLatitudeRef] = place.latitude < 0 ? "S" : "N"
                gps[kCGImagePropertyGPSLongitude] = abs(place.longitude)
                gps[kCGImagePropertyGPSLongitudeRef] = place.longitude < 0 ? "W" : "E"
            }
        }

        var out = metadata
        out[kCGImagePropertyExifDictionary] = exif.isEmpty ? nil : exif
        out[kCGImagePropertyTIFFDictionary] = tiff.isEmpty ? nil : tiff
        out[kCGImagePropertyExifAuxDictionary] = aux.isEmpty ? nil : aux
        out[kCGImagePropertyGPSDictionary] = gps.isEmpty ? nil : gps
        return out
    }
}

extension CLLocationCoordinate2D {
    init(_ place: GeoPoint) { self.init(latitude: place.latitude, longitude: place.longitude) }
}

extension GeoPoint {
    init?(_ coordinate: CLLocationCoordinate2D) { self.init(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}
