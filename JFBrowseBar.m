#import "JFBrowseBar.h"
#import "JFClient.h"

enum { kSort, kGenre, kYear, kShow };

// The list inside the popover.
@interface JFPickList : UITableViewController
- (id)initWithNames:(NSArray *)names selected:(NSUInteger)selected done:(void (^)(NSUInteger index))done;
@end

@implementation JFPickList {
    NSArray *_names;
    NSUInteger _selected;
    void (^_done)(NSUInteger);
}

- (id)initWithNames:(NSArray *)names selected:(NSUInteger)selected done:(void (^)(NSUInteger))done {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _names = names;
        _selected = selected;
        _done = [done copy];
        self.contentSizeForViewInPopover = CGSizeMake(260, MIN([names count], 10) * 44);
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return [_names count]; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"Pick"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Pick"];
    cell.textLabel.text = [_names objectAtIndex:ip.row];
    cell.accessoryType = (NSUInteger)ip.row == _selected
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip { _done(ip.row); }

@end

@implementation JFBrowseBar {
    UISegmentedControl *_control;
    UIPopoverController *_popover;
    NSString *_types, *_viewId;
    NSUInteger _sort;
    NSMutableDictionary *_saved;   // choices for each kind of library
    NSMutableDictionary *_lists;   // genre and year names already fetched
}

- (NSArray *)sortNames {
    return [NSArray arrayWithObjects:@"Name", @"Recently added", @"Release date", @"Rating", nil];
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _saved = [NSMutableDictionary dictionary];
        _lists = [NSMutableDictionary dictionary];
        _control = [[UISegmentedControl alloc] initWithItems:
                    [NSArray arrayWithObjects:@"Sort", @"Genre", @"Year", @"Show", nil]];
        _control.segmentedControlStyle = UISegmentedControlStyleBar;
        _control.tintColor = [UIColor colorWithWhite:0.25 alpha:1];
        _control.momentary = YES;  // each segment is a button
        [_control addTarget:self action:@selector(tapped) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_control];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = MIN(self.bounds.size.width - 20, 680);
    _control.frame = CGRectMake(floorf((self.bounds.size.width - w) / 2), floorf((self.bounds.size.height - 30) / 2),
                                w, 30);
}

- (void)setControlHidden:(BOOL)hidden {
    _control.hidden = hidden;
    if (hidden) [self dismiss];
}

- (void)dismiss {
    [_popover dismissPopoverAnimated:NO];
    _popover = nil;
}

- (BOOL)isFiltering { return _genre || _year || _unwatched; }

- (NSString *)sortBy {
    if (_sort == 1) {  // a show counts as new when an episode arrives
        return [_types isEqualToString:@"Series"] ? @"DateLastContentAdded,SortName" : @"DateCreated,SortName";
    }
    if (_sort == 2) return @"PremiereDate,SortName";
    if (_sort == 3) return @"CommunityRating,SortName";
    return @"SortName";
}

- (BOOL)descending { return _sort != 0; }

- (void)showTitles {
    [_control setTitle:[@"Sort: " stringByAppendingString:[[self sortNames] objectAtIndex:_sort]]
     forSegmentAtIndex:kSort];
    [_control setTitle:(_genre ? _genre : @"All genres") forSegmentAtIndex:kGenre];
    [_control setTitle:(_year ? _year : @"All years") forSegmentAtIndex:kYear];
    [_control setTitle:(_unwatched ? @"✓ Unwatched only" : @"Watched and unwatched") forSegmentAtIndex:kShow];
}

- (void)showTypes:(NSString *)types viewId:(NSString *)viewId {
    _viewId = [viewId copy];
    if (![types isEqualToString:_types]) {
        [self dismiss];
        if (_types) {
            NSMutableDictionary *old = [NSMutableDictionary dictionary];
            [old setObject:[NSNumber numberWithUnsignedInteger:_sort] forKey:@"sort"];
            [old setObject:[NSNumber numberWithBool:_unwatched] forKey:@"unwatched"];
            if (_genre) [old setObject:_genre forKey:@"genre"];
            if (_year) [old setObject:_year forKey:@"year"];
            [_saved setObject:old forKey:_types];
        }
        _types = [types copy];
        NSDictionary *mine = [_saved objectForKey:types];
        _sort = [[mine objectForKey:@"sort"] unsignedIntegerValue];
        _unwatched = [[mine objectForKey:@"unwatched"] boolValue];
        _genre = [mine objectForKey:@"genre"];
        _year = [mine objectForKey:@"year"];
    }
    [self showTitles];
}

- (void)apply {
    [self dismiss];
    [self showTitles];
    if (_changed) _changed();
}

- (void)pickFrom:(NSArray *)names selected:(NSUInteger)selected segment:(NSInteger)segment
            done:(void (^)(NSUInteger))done {
    [self dismiss];
    if (!self.window) return;  // the screen was left while the list was loading
    JFPickList *list = [[JFPickList alloc] initWithNames:names selected:selected done:done];
    _popover = [[UIPopoverController alloc] initWithContentViewController:list];
    CGFloat w = _control.bounds.size.width / 4;
    [_popover presentPopoverFromRect:CGRectMake(w * segment, 0, w, 30) inView:_control
            permittedArrowDirections:UIPopoverArrowDirectionUp animated:YES];
}

// Genre or year: "All" followed by what the server has.
- (void)pickNamed:(NSString *)kind segment:(NSInteger)segment {
    NSString *types = _types;
    NSString *cacheKey = [NSString stringWithFormat:@"%@ %@ %@", kind, types, _viewId];
    void (^show)(NSArray *) = ^(NSArray *values) {
        NSString *all = segment == kGenre ? @"All genres" : @"All years";
        NSArray *names = [[NSArray arrayWithObject:all] arrayByAddingObjectsFromArray:values];
        NSString *current = segment == kGenre ? _genre : _year;
        NSUInteger selected = current ? [names indexOfObject:current] : 0;
        [self pickFrom:names selected:selected segment:segment done:^(NSUInteger index) {
            NSString *value = index ? [names objectAtIndex:index] : nil;
            if (segment == kGenre) _genre = value;
            else _year = value;
            [self apply];
        }];
    };
    NSArray *cached = [_lists objectForKey:cacheKey];
    if (cached) {
        show(cached);
        return;
    }
    [[JFClient shared] fetchNamesOfKind:kind types:types inView:_viewId completion:^(id names, NSError *error) {
        if (error || types != _types) return;
        // Newest years first.
        if (segment == kYear) names = [[names sortedArrayUsingSelector:@selector(compare:)]
                                       reverseObjectEnumerator].allObjects;
        [_lists setObject:names forKey:cacheKey];
        show(names);
    }];
}

- (void)tapped {
    NSInteger segment = _control.selectedSegmentIndex;
    if (segment == kShow) {
        _unwatched = !_unwatched;
        [self apply];
    } else if (segment == kSort) {
        [self pickFrom:[self sortNames] selected:_sort segment:segment done:^(NSUInteger index) {
            _sort = index;
            [self apply];
        }];
    } else {
        [self pickNamed:(segment == kGenre ? @"Genres" : @"Years") segment:segment];
    }
}

@end
