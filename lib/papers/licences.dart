/// PDFium and its parts on the licence page: the viewer's download does not register
/// them. The texts come from tool/vendor_pdfium_licences.py.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const pdfiumLicenceFolder = 'assets/licenses/pdfium/';

Stream<LicenseEntry> pdfiumLicences() async* {
  final assets = await AssetManifest.loadFromAssetBundle(rootBundle);
  for (final path in assets.listAssets()) {
    if (!path.startsWith(pdfiumLicenceFolder)) continue;
    final name = path.substring(pdfiumLicenceFolder.length).split('.').first;
    final data = await rootBundle.load(path);
    var bytes = Uint8List.sublistView(data);
    if (path.endsWith('.gz')) bytes = Uint8List.fromList(gzip.decode(bytes));
    yield LicenseEntryWithLineBreaks(['PDFium: $name'], utf8.decode(bytes));
  }
}
