#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// In-memory bridge to the statically linked qpdf library.
@interface SegmentPDFObjectCopy : NSObject
+ (nullable instancetype)make;
- (BOOL)addSource:(NSData *)pdf NS_SWIFT_NAME(addSource(_:));
- (BOOL)appendPage:(NSInteger)page fromSource:(NSInteger)source NS_SWIFT_NAME(appendPage(_:fromSource:));
- (BOOL)prepareAnnotationsOnPage:(NSInteger)page count:(NSInteger)count NS_SWIFT_NAME(prepareAnnotations(onPage:count:));
- (BOOL)rebindLink:(NSInteger)position onPage:(NSInteger)page toPage:(NSInteger)target
              left:(CGFloat)left top:(CGFloat)top zoom:(CGFloat)zoom
    NS_SWIFT_NAME(rebindLink(_:onPage:toPage:left:top:zoom:));
- (BOOL)removeAnnotation:(NSInteger)position onPage:(NSInteger)page NS_SWIFT_NAME(removeAnnotation(_:onPage:));
- (BOOL)copyCommonArchivalOutputIntent;
- (nullable NSData *)pdfWithMetadata:(NSData *)metadata NS_SWIFT_NAME(pdf(metadata:));
@end

NS_ASSUME_NONNULL_END
