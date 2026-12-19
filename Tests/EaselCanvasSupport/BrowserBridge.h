#import "CraEngine.h"

@interface EaselColorObserver : NSObject <CraBrowserDelegate>
@property (nonatomic, copy) NSString *background;
@property (nonatomic, copy) NSString *theme;
@property (nonatomic, copy) NSString *openedURL;
@end
