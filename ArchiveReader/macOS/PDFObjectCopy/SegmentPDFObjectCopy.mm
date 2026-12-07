#import "SegmentPDFObjectCopy.h"
#import <PDFKit/PDFKit.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <vector>
#include <qpdf/Buffer.hh>
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFWriter.hh>

using Object = QPDFObjectHandle;

@implementation SegmentPDFObjectCopy {
    // qpdf reads stream bytes lazily. The copied NSData snapshots outlive both
    // the input documents and the writer, and no source path is opened here.
    NSMutableArray<NSData *> *_sourceBytes;
    std::vector<std::unique_ptr<QPDF>> _sources;
    QPDF _output;
    std::string _version;
}

+ (instancetype)make {
    try {
        SegmentPDFObjectCopy *copy = [[self alloc] init];
        copy->_sourceBytes = [NSMutableArray array];
        copy->_output.emptyPDF();
        copy->_output.setSuppressWarnings(true);
        copy->_version = "1.7";
        return copy;
    } catch (const std::exception &) {
        return nil;
    }
}

- (BOOL)addSource:(NSData *)pdf {
    try {
        auto source = std::make_unique<QPDF>();
        source->setSuppressWarnings(true);
        NSData *bytes = [pdf copy];
        source->processMemoryFile("segment source", static_cast<const char *>(bytes.bytes), bytes.length);
        if (source->isEncrypted()) return NO;
        _version = std::max(_version, source->getPDFVersion());
        [_sourceBytes addObject:bytes];
        _sources.push_back(std::move(source));
        return YES;
    } catch (const std::exception &) {
        return NO;
    }
}

- (BOOL)appendPage:(NSInteger)page fromSource:(NSInteger)source {
    try {
        auto original = _sources.at(source)->getAllPages().at(page);
        QPDFPageDocumentHelper(_output).addPage(QPDFPageObjectHelper(original), false);
        return YES;
    } catch (const std::exception &) {
        return NO;
    }
}

- (BOOL)prepareAnnotationsOnPage:(NSInteger)page count:(NSInteger)count {
    try {
        auto owner = _output.getAllPages().at(page);
        auto annotations = owner.getKey("/Annots");
        if (annotations.isNull()) return count == 0;
        if (!annotations.isArray() || annotations.getArrayNItems() != count) return NO;
        // An indirect annotation array can be shared. Each output page gets
        // its own array before any links are changed.
        owner.replaceKey("/Annots", Object::newArray(annotations.getArrayAsVector()));
        return YES;
    } catch (const std::exception &) {
        return NO;
    }
}

static Object destinationNumber(CGFloat value) {
    return value == kPDFDestinationUnspecifiedValue || !std::isfinite(value)
        ? Object::newNull()
        : Object::newReal(value, 15);
}

- (BOOL)rebindLink:(NSInteger)position onPage:(NSInteger)page toPage:(NSInteger)target
              left:(CGFloat)left top:(CGFloat)top zoom:(CGFloat)zoom {
    try {
        const auto &pages = _output.getAllPages();
        auto annotations = pages.at(page).getKey("/Annots");
        auto original = annotations.getArrayItem(static_cast<int>(position));
        if (!original.getKey("/Subtype").isNameAndEquals("/Link")) return NO;

        auto link = Object::newDictionary(original.getDictAsMap());
        auto action = link.getKey("/A");
        bool hasAction = action.isDictionary() && action.getKey("/S").isNameAndEquals("/GoTo");
        auto destination = hasAction ? action.getKey("/D") : link.getKey("/Dest");
        if (destination.isArray() && destination.getArrayNItems() >= 2) {
            // Preserve the original destination mode and parameters (/Fit, /XYZ, etc.).
            // qpdf replaces references to not-yet-copied pages with null on import.
            auto parameters = destination.getArrayAsVector();
            parameters.front() = pages.at(target);
            destination = Object::newArray(parameters);
        } else {
            // A document-level named destination is represented by its resolved PDFKit values.
            destination = Object::newArray({pages.at(target), Object::newName("/XYZ"),
                                            destinationNumber(left), destinationNumber(top),
                                            destinationNumber(zoom)});
        }

        if (hasAction) {
            action = Object::newDictionary(action.getDictAsMap());
            action.replaceKey("/D", destination);
            link.replaceKey("/A", action);
        } else {
            link.replaceKey("/Dest", destination);
        }

        // A link annotation must remain indirect in PDF/A. Detach any shared
        // annotation or action before rebinding it for this page.
        annotations.setArrayItem(static_cast<int>(position), _output.makeIndirectObject(link));
        return YES;
    } catch (const std::exception &) {
        return NO;
    }
}

- (BOOL)removeAnnotation:(NSInteger)position onPage:(NSInteger)page {
    try {
        auto owner = _output.getAllPages().at(page);
        auto annotations = owner.getKey("/Annots");
        auto annotation = annotations.getArrayItem(static_cast<int>(position));
        if (!annotation.getKey("/Subtype").isNameAndEquals("/Link")) return NO;
        annotations.eraseItem(static_cast<int>(position));
        if (annotations.getArrayNItems() == 0) owner.removeKey("/Annots");
        return YES;
    } catch (const std::exception &) {
        return NO;
    }
}

static Object archivalOutputIntent(QPDF &source) {
    auto intents = source.getRoot().getKey("/OutputIntents");
    if (!intents.isArray() || intents.getArrayNItems() != 1) return Object::newNull();
    auto intent = intents.getArrayItem(0);
    return intent.isDictionary() && intent.getKey("/S").isNameAndEquals("/GTS_PDFA1")
        ? intent : Object::newNull();
}

- (BOOL)copyCommonArchivalOutputIntent {
    try {
        if (_sources.empty() || _version != "1.7") return NO;
        auto first = archivalOutputIntent(*_sources.front());
        if (first.isNull()) return NO;
        auto profile = first.getKey("/DestOutputProfile");
        if (!profile.isStream()) return NO;
        if (_sources.size() > 1) {
            auto raw = profile.getRawStreamData();
            for (size_t index = 1; index < _sources.size(); ++index) {
                auto intent = archivalOutputIntent(*_sources[index]);
                if (intent.isNull()) return NO;
                auto other = intent.getKey("/DestOutputProfile");
                if (!other.isStream()) return NO;
                for (auto key : {"/N", "/Filter", "/DecodeParms"}) {
                    if (profile.getDict().getKey(key).unparseResolved() !=
                        other.getDict().getKey(key).unparseResolved()) return NO;
                }
                auto bytes = other.getRawStreamData();
                if (raw->getSize() != bytes->getSize() ||
                    std::memcmp(raw->getBuffer(), bytes->getBuffer(), raw->getSize()) != 0) return NO;
            }
        }
        // copyForeignObject accepts indirect objects. An output intent dictionary
        // can be direct even though its ICC profile stream is always indirect.
        auto &source = *_sources.front();
        auto intent = _output.copyForeignObject(first.isIndirect() ? first : source.makeIndirectObject(first));
        _output.getRoot().replaceKey("/OutputIntents", Object::newArray({intent}));
        return YES;
    } catch (const std::exception &) {
        return NO;
    }
}

- (NSData *)pdfWithMetadata:(NSData *)metadata {
    try {
        auto xmp = _output.newStream(std::string(static_cast<const char *>(metadata.bytes), metadata.length));
        xmp.getDict().replaceKey("/Type", Object::newName("/Metadata"));
        xmp.getDict().replaceKey("/Subtype", Object::newName("/XML"));
        _output.getRoot().replaceKey("/Metadata", xmp);

        QPDFWriter writer(_output);
        writer.setOutputMemory();
        writer.setMinimumPDFVersion(_version);
        writer.setDecodeLevel(qpdf_dl_none);
        writer.setCompressStreams(false);
        writer.setNewlineBeforeEndstream(true); // Required by PDF/A.
        writer.write();
        if (_output.anyWarnings()) return nil;
        for (const auto &source : _sources) {
            if (source->anyWarnings()) return nil;
        }
        auto bytes = writer.getBufferSharedPointer();
        return [[NSData alloc] initWithBytesNoCopy:bytes->getBuffer()
                                           length:bytes->getSize()
                                      deallocator:^(void *, NSUInteger) {
            // The NSData owns this shared reference to qpdf's output buffer.
            (void)bytes.get();
        }];
    } catch (const std::exception &) {
        return nil;
    }
}
@end
