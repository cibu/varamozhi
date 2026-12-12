#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface VaramozhiCoreEngine : NSObject

@property(class, nonatomic, readonly) VaramozhiCoreEngine *shared;

@property(nonatomic, readonly) NSString *fingerprintHex;
@property(nonatomic, readonly) NSUInteger ruleCount;
@property(nonatomic, readonly) NSString *relatedKey;

- (NSString *)transliterateWord:(NSString *)raw NS_SWIFT_NAME(transliterateWord(_:));
- (NSString *)transliterateFromContext:(NSString *)contextPrefix
                                   raw:(NSString *)raw
    NS_SWIFT_NAME(transliterateFromContext(_:raw:));
- (NSArray<NSString *> *)relatedEmojisForOutput:(NSString *)output
    NS_SWIFT_NAME(relatedEmojis(forOutput:));

@end

NS_ASSUME_NONNULL_END
