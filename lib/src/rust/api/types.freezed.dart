// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'types.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$TimelineItem {

 Object get field0;



@override
bool operator ==(Object other) {
  final _this = this as TimelineItem;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TimelineItem&&const DeepCollectionEquality().equals(other.field0, _this.field0));
}


@override
int get hashCode {
  final _this = this as TimelineItem;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.field0));
}

@override
String toString() {
  final _this = this as TimelineItem;
  return 'TimelineItem(field0: ${_this.field0})';
}


}

/// @nodoc
class $TimelineItemCopyWith<$Res>  {
$TimelineItemCopyWith(TimelineItem _, $Res Function(TimelineItem) __);
}


/// Adds pattern-matching-related methods to [TimelineItem].
extension TimelineItemPatterns on TimelineItem {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( TimelineItem_Step value)?  step,TResult Function( TimelineItem_Stop value)?  stop,required TResult orElse(),}){
final _that = this;
switch (_that) {
case TimelineItem_Step() when step != null:
return step(_that);case TimelineItem_Stop() when stop != null:
return stop(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( TimelineItem_Step value)  step,required TResult Function( TimelineItem_Stop value)  stop,}){
final _that = this;
switch (_that) {
case TimelineItem_Step():
return step(_that);case TimelineItem_Stop():
return stop(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( TimelineItem_Step value)?  step,TResult? Function( TimelineItem_Stop value)?  stop,}){
final _that = this;
switch (_that) {
case TimelineItem_Step() when step != null:
return step(_that);case TimelineItem_Stop() when stop != null:
return stop(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( StepView field0)?  step,TResult Function( ReviewStop field0)?  stop,required TResult orElse(),}) {final _that = this;
switch (_that) {
case TimelineItem_Step() when step != null:
return step(_that.field0);case TimelineItem_Stop() when stop != null:
return stop(_that.field0);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( StepView field0)  step,required TResult Function( ReviewStop field0)  stop,}) {final _that = this;
switch (_that) {
case TimelineItem_Step():
return step(_that.field0);case TimelineItem_Stop():
return stop(_that.field0);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( StepView field0)?  step,TResult? Function( ReviewStop field0)?  stop,}) {final _that = this;
switch (_that) {
case TimelineItem_Step() when step != null:
return step(_that.field0);case TimelineItem_Stop() when stop != null:
return stop(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class TimelineItem_Step extends TimelineItem {
  const TimelineItem_Step(this.field0): super._();
  

@override final  StepView field0;

/// Create a copy of TimelineItem
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TimelineItem_StepCopyWith<TimelineItem_Step> get copyWith => _$TimelineItem_StepCopyWithImpl<TimelineItem_Step>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TimelineItem_Step&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'TimelineItem.step(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TimelineItem_StepCopyWith<$Res> implements $TimelineItemCopyWith<$Res> {
  factory $TimelineItem_StepCopyWith(TimelineItem_Step value, $Res Function(TimelineItem_Step) _then) = _$TimelineItem_StepCopyWithImpl;
@useResult
$Res call({
 StepView field0
});




}
/// @nodoc
class _$TimelineItem_StepCopyWithImpl<$Res>
    implements $TimelineItem_StepCopyWith<$Res> {
  _$TimelineItem_StepCopyWithImpl(this._self, this._then);

  final TimelineItem_Step _self;
  final $Res Function(TimelineItem_Step) _then;

/// Create a copy of TimelineItem
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TimelineItem_Step(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as StepView,
  ));
}


}

/// @nodoc


class TimelineItem_Stop extends TimelineItem {
  const TimelineItem_Stop(this.field0): super._();
  

@override final  ReviewStop field0;

/// Create a copy of TimelineItem
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TimelineItem_StopCopyWith<TimelineItem_Stop> get copyWith => _$TimelineItem_StopCopyWithImpl<TimelineItem_Stop>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TimelineItem_Stop&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'TimelineItem.stop(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TimelineItem_StopCopyWith<$Res> implements $TimelineItemCopyWith<$Res> {
  factory $TimelineItem_StopCopyWith(TimelineItem_Stop value, $Res Function(TimelineItem_Stop) _then) = _$TimelineItem_StopCopyWithImpl;
@useResult
$Res call({
 ReviewStop field0
});




}
/// @nodoc
class _$TimelineItem_StopCopyWithImpl<$Res>
    implements $TimelineItem_StopCopyWith<$Res> {
  _$TimelineItem_StopCopyWithImpl(this._self, this._then);

  final TimelineItem_Stop _self;
  final $Res Function(TimelineItem_Stop) _then;

/// Create a copy of TimelineItem
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TimelineItem_Stop(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as ReviewStop,
  ));
}


}

/// @nodoc
mixin _$TurnEvent {





@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TurnEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'TurnEvent()';
}


}

/// @nodoc
class $TurnEventCopyWith<$Res>  {
$TurnEventCopyWith(TurnEvent _, $Res Function(TurnEvent) __);
}


/// Adds pattern-matching-related methods to [TurnEvent].
extension TurnEventPatterns on TurnEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( TurnEvent_Text value)?  text,TResult Function( TurnEvent_Done value)?  done,TResult Function( TurnEvent_Failed value)?  failed,TResult Function( TurnEvent_LimitReached value)?  limitReached,required TResult orElse(),}){
final _that = this;
switch (_that) {
case TurnEvent_Text() when text != null:
return text(_that);case TurnEvent_Done() when done != null:
return done(_that);case TurnEvent_Failed() when failed != null:
return failed(_that);case TurnEvent_LimitReached() when limitReached != null:
return limitReached(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( TurnEvent_Text value)  text,required TResult Function( TurnEvent_Done value)  done,required TResult Function( TurnEvent_Failed value)  failed,required TResult Function( TurnEvent_LimitReached value)  limitReached,}){
final _that = this;
switch (_that) {
case TurnEvent_Text():
return text(_that);case TurnEvent_Done():
return done(_that);case TurnEvent_Failed():
return failed(_that);case TurnEvent_LimitReached():
return limitReached(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( TurnEvent_Text value)?  text,TResult? Function( TurnEvent_Done value)?  done,TResult? Function( TurnEvent_Failed value)?  failed,TResult? Function( TurnEvent_LimitReached value)?  limitReached,}){
final _that = this;
switch (_that) {
case TurnEvent_Text() when text != null:
return text(_that);case TurnEvent_Done() when done != null:
return done(_that);case TurnEvent_Failed() when failed != null:
return failed(_that);case TurnEvent_LimitReached() when limitReached != null:
return limitReached(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String field0)?  text,TResult Function( List<ThreadMessage> messages)?  done,TResult Function( TurnFailure field0)?  failed,TResult Function( int replies)?  limitReached,required TResult orElse(),}) {final _that = this;
switch (_that) {
case TurnEvent_Text() when text != null:
return text(_that.field0);case TurnEvent_Done() when done != null:
return done(_that.messages);case TurnEvent_Failed() when failed != null:
return failed(_that.field0);case TurnEvent_LimitReached() when limitReached != null:
return limitReached(_that.replies);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String field0)  text,required TResult Function( List<ThreadMessage> messages)  done,required TResult Function( TurnFailure field0)  failed,required TResult Function( int replies)  limitReached,}) {final _that = this;
switch (_that) {
case TurnEvent_Text():
return text(_that.field0);case TurnEvent_Done():
return done(_that.messages);case TurnEvent_Failed():
return failed(_that.field0);case TurnEvent_LimitReached():
return limitReached(_that.replies);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String field0)?  text,TResult? Function( List<ThreadMessage> messages)?  done,TResult? Function( TurnFailure field0)?  failed,TResult? Function( int replies)?  limitReached,}) {final _that = this;
switch (_that) {
case TurnEvent_Text() when text != null:
return text(_that.field0);case TurnEvent_Done() when done != null:
return done(_that.messages);case TurnEvent_Failed() when failed != null:
return failed(_that.field0);case TurnEvent_LimitReached() when limitReached != null:
return limitReached(_that.replies);case _:
  return null;

}
}

}

/// @nodoc


class TurnEvent_Text extends TurnEvent {
  const TurnEvent_Text(this.field0): super._();
  

 final  String field0;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TurnEvent_TextCopyWith<TurnEvent_Text> get copyWith => _$TurnEvent_TextCopyWithImpl<TurnEvent_Text>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TurnEvent_Text&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'TurnEvent.text(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TurnEvent_TextCopyWith<$Res> implements $TurnEventCopyWith<$Res> {
  factory $TurnEvent_TextCopyWith(TurnEvent_Text value, $Res Function(TurnEvent_Text) _then) = _$TurnEvent_TextCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$TurnEvent_TextCopyWithImpl<$Res>
    implements $TurnEvent_TextCopyWith<$Res> {
  _$TurnEvent_TextCopyWithImpl(this._self, this._then);

  final TurnEvent_Text _self;
  final $Res Function(TurnEvent_Text) _then;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TurnEvent_Text(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class TurnEvent_Done extends TurnEvent {
  const TurnEvent_Done({required  List<ThreadMessage> messages}): _messages = messages,super._();
  

 final  List<ThreadMessage> _messages;
 List<ThreadMessage> get messages {
  if (_messages is EqualUnmodifiableListView) return _messages;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_messages);
}


/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TurnEvent_DoneCopyWith<TurnEvent_Done> get copyWith => _$TurnEvent_DoneCopyWithImpl<TurnEvent_Done>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TurnEvent_Done&&const DeepCollectionEquality().equals(other.messages, _messages));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(_messages));
}

@override
String toString() {
    return 'TurnEvent.done(messages: $messages)';
}


}

/// @nodoc
abstract mixin class $TurnEvent_DoneCopyWith<$Res> implements $TurnEventCopyWith<$Res> {
  factory $TurnEvent_DoneCopyWith(TurnEvent_Done value, $Res Function(TurnEvent_Done) _then) = _$TurnEvent_DoneCopyWithImpl;
@useResult
$Res call({
 List<ThreadMessage> messages
});




}
/// @nodoc
class _$TurnEvent_DoneCopyWithImpl<$Res>
    implements $TurnEvent_DoneCopyWith<$Res> {
  _$TurnEvent_DoneCopyWithImpl(this._self, this._then);

  final TurnEvent_Done _self;
  final $Res Function(TurnEvent_Done) _then;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? messages = null,}) {
  return _then(TurnEvent_Done(
messages: null == messages ? _self._messages : messages // ignore: cast_nullable_to_non_nullable
as List<ThreadMessage>,
  ));
}


}

/// @nodoc


class TurnEvent_Failed extends TurnEvent {
  const TurnEvent_Failed(this.field0): super._();
  

 final  TurnFailure field0;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TurnEvent_FailedCopyWith<TurnEvent_Failed> get copyWith => _$TurnEvent_FailedCopyWithImpl<TurnEvent_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TurnEvent_Failed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'TurnEvent.failed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TurnEvent_FailedCopyWith<$Res> implements $TurnEventCopyWith<$Res> {
  factory $TurnEvent_FailedCopyWith(TurnEvent_Failed value, $Res Function(TurnEvent_Failed) _then) = _$TurnEvent_FailedCopyWithImpl;
@useResult
$Res call({
 TurnFailure field0
});




}
/// @nodoc
class _$TurnEvent_FailedCopyWithImpl<$Res>
    implements $TurnEvent_FailedCopyWith<$Res> {
  _$TurnEvent_FailedCopyWithImpl(this._self, this._then);

  final TurnEvent_Failed _self;
  final $Res Function(TurnEvent_Failed) _then;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TurnEvent_Failed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as TurnFailure,
  ));
}


}

/// @nodoc


class TurnEvent_LimitReached extends TurnEvent {
  const TurnEvent_LimitReached({required this.replies}): super._();
  

 final  int replies;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TurnEvent_LimitReachedCopyWith<TurnEvent_LimitReached> get copyWith => _$TurnEvent_LimitReachedCopyWithImpl<TurnEvent_LimitReached>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TurnEvent_LimitReached&&(identical(other.replies, replies) || other.replies == replies));
}


@override
int get hashCode {
    return Object.hash(runtimeType,replies);
}

@override
String toString() {
    return 'TurnEvent.limitReached(replies: $replies)';
}


}

/// @nodoc
abstract mixin class $TurnEvent_LimitReachedCopyWith<$Res> implements $TurnEventCopyWith<$Res> {
  factory $TurnEvent_LimitReachedCopyWith(TurnEvent_LimitReached value, $Res Function(TurnEvent_LimitReached) _then) = _$TurnEvent_LimitReachedCopyWithImpl;
@useResult
$Res call({
 int replies
});




}
/// @nodoc
class _$TurnEvent_LimitReachedCopyWithImpl<$Res>
    implements $TurnEvent_LimitReachedCopyWith<$Res> {
  _$TurnEvent_LimitReachedCopyWithImpl(this._self, this._then);

  final TurnEvent_LimitReached _self;
  final $Res Function(TurnEvent_LimitReached) _then;

/// Create a copy of TurnEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? replies = null,}) {
  return _then(TurnEvent_LimitReached(
replies: null == replies ? _self.replies : replies // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc
mixin _$TutorEvent {

 Object get field0;



@override
bool operator ==(Object other) {
  final _this = this as TutorEvent;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorEvent&&const DeepCollectionEquality().equals(other.field0, _this.field0));
}


@override
int get hashCode {
  final _this = this as TutorEvent;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.field0));
}

@override
String toString() {
  final _this = this as TutorEvent;
  return 'TutorEvent(field0: ${_this.field0})';
}


}

/// @nodoc
class $TutorEventCopyWith<$Res>  {
$TutorEventCopyWith(TutorEvent _, $Res Function(TutorEvent) __);
}


/// Adds pattern-matching-related methods to [TutorEvent].
extension TutorEventPatterns on TutorEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( TutorEvent_Text value)?  text,TResult Function( TutorEvent_Done value)?  done,required TResult orElse(),}){
final _that = this;
switch (_that) {
case TutorEvent_Text() when text != null:
return text(_that);case TutorEvent_Done() when done != null:
return done(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( TutorEvent_Text value)  text,required TResult Function( TutorEvent_Done value)  done,}){
final _that = this;
switch (_that) {
case TutorEvent_Text():
return text(_that);case TutorEvent_Done():
return done(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( TutorEvent_Text value)?  text,TResult? Function( TutorEvent_Done value)?  done,}){
final _that = this;
switch (_that) {
case TutorEvent_Text() when text != null:
return text(_that);case TutorEvent_Done() when done != null:
return done(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String field0)?  text,TResult Function( TutorOutcome field0)?  done,required TResult orElse(),}) {final _that = this;
switch (_that) {
case TutorEvent_Text() when text != null:
return text(_that.field0);case TutorEvent_Done() when done != null:
return done(_that.field0);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String field0)  text,required TResult Function( TutorOutcome field0)  done,}) {final _that = this;
switch (_that) {
case TutorEvent_Text():
return text(_that.field0);case TutorEvent_Done():
return done(_that.field0);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String field0)?  text,TResult? Function( TutorOutcome field0)?  done,}) {final _that = this;
switch (_that) {
case TutorEvent_Text() when text != null:
return text(_that.field0);case TutorEvent_Done() when done != null:
return done(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class TutorEvent_Text extends TutorEvent {
  const TutorEvent_Text(this.field0): super._();
  

@override final  String field0;

/// Create a copy of TutorEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TutorEvent_TextCopyWith<TutorEvent_Text> get copyWith => _$TutorEvent_TextCopyWithImpl<TutorEvent_Text>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorEvent_Text&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'TutorEvent.text(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TutorEvent_TextCopyWith<$Res> implements $TutorEventCopyWith<$Res> {
  factory $TutorEvent_TextCopyWith(TutorEvent_Text value, $Res Function(TutorEvent_Text) _then) = _$TutorEvent_TextCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$TutorEvent_TextCopyWithImpl<$Res>
    implements $TutorEvent_TextCopyWith<$Res> {
  _$TutorEvent_TextCopyWithImpl(this._self, this._then);

  final TutorEvent_Text _self;
  final $Res Function(TutorEvent_Text) _then;

/// Create a copy of TutorEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TutorEvent_Text(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class TutorEvent_Done extends TutorEvent {
  const TutorEvent_Done(this.field0): super._();
  

@override final  TutorOutcome field0;

/// Create a copy of TutorEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TutorEvent_DoneCopyWith<TutorEvent_Done> get copyWith => _$TutorEvent_DoneCopyWithImpl<TutorEvent_Done>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorEvent_Done&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode {
    return Object.hash(runtimeType,field0);
}

@override
String toString() {
    return 'TutorEvent.done(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $TutorEvent_DoneCopyWith<$Res> implements $TutorEventCopyWith<$Res> {
  factory $TutorEvent_DoneCopyWith(TutorEvent_Done value, $Res Function(TutorEvent_Done) _then) = _$TutorEvent_DoneCopyWithImpl;
@useResult
$Res call({
 TutorOutcome field0
});


$TutorOutcomeCopyWith<$Res> get field0;

}
/// @nodoc
class _$TutorEvent_DoneCopyWithImpl<$Res>
    implements $TutorEvent_DoneCopyWith<$Res> {
  _$TutorEvent_DoneCopyWithImpl(this._self, this._then);

  final TutorEvent_Done _self;
  final $Res Function(TutorEvent_Done) _then;

/// Create a copy of TutorEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(TutorEvent_Done(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as TutorOutcome,
  ));
}

/// Create a copy of TutorEvent
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$TutorOutcomeCopyWith<$Res> get field0 {
  
  return $TutorOutcomeCopyWith<$Res>(_self.field0, (value) {
    return _then(_self.copyWith(field0: value));
  });
}
}

/// @nodoc
mixin _$TutorOutcome {





@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorOutcome);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'TutorOutcome()';
}


}

/// @nodoc
class $TutorOutcomeCopyWith<$Res>  {
$TutorOutcomeCopyWith(TutorOutcome _, $Res Function(TutorOutcome) __);
}


/// Adds pattern-matching-related methods to [TutorOutcome].
extension TutorOutcomePatterns on TutorOutcome {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( TutorOutcome_PlanUpdated value)?  planUpdated,TResult Function( TutorOutcome_SuggestionWithdrawn value)?  suggestionWithdrawn,TResult Function( TutorOutcome_NoChange value)?  noChange,TResult Function( TutorOutcome_ReplyUnusable value)?  replyUnusable,required TResult orElse(),}){
final _that = this;
switch (_that) {
case TutorOutcome_PlanUpdated() when planUpdated != null:
return planUpdated(_that);case TutorOutcome_SuggestionWithdrawn() when suggestionWithdrawn != null:
return suggestionWithdrawn(_that);case TutorOutcome_NoChange() when noChange != null:
return noChange(_that);case TutorOutcome_ReplyUnusable() when replyUnusable != null:
return replyUnusable(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( TutorOutcome_PlanUpdated value)  planUpdated,required TResult Function( TutorOutcome_SuggestionWithdrawn value)  suggestionWithdrawn,required TResult Function( TutorOutcome_NoChange value)  noChange,required TResult Function( TutorOutcome_ReplyUnusable value)  replyUnusable,}){
final _that = this;
switch (_that) {
case TutorOutcome_PlanUpdated():
return planUpdated(_that);case TutorOutcome_SuggestionWithdrawn():
return suggestionWithdrawn(_that);case TutorOutcome_NoChange():
return noChange(_that);case TutorOutcome_ReplyUnusable():
return replyUnusable(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( TutorOutcome_PlanUpdated value)?  planUpdated,TResult? Function( TutorOutcome_SuggestionWithdrawn value)?  suggestionWithdrawn,TResult? Function( TutorOutcome_NoChange value)?  noChange,TResult? Function( TutorOutcome_ReplyUnusable value)?  replyUnusable,}){
final _that = this;
switch (_that) {
case TutorOutcome_PlanUpdated() when planUpdated != null:
return planUpdated(_that);case TutorOutcome_SuggestionWithdrawn() when suggestionWithdrawn != null:
return suggestionWithdrawn(_that);case TutorOutcome_NoChange() when noChange != null:
return noChange(_that);case TutorOutcome_ReplyUnusable() when replyUnusable != null:
return replyUnusable(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( List<AddedOp> added)?  planUpdated,TResult Function()?  suggestionWithdrawn,TResult Function()?  noChange,TResult Function()?  replyUnusable,required TResult orElse(),}) {final _that = this;
switch (_that) {
case TutorOutcome_PlanUpdated() when planUpdated != null:
return planUpdated(_that.added);case TutorOutcome_SuggestionWithdrawn() when suggestionWithdrawn != null:
return suggestionWithdrawn();case TutorOutcome_NoChange() when noChange != null:
return noChange();case TutorOutcome_ReplyUnusable() when replyUnusable != null:
return replyUnusable();case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( List<AddedOp> added)  planUpdated,required TResult Function()  suggestionWithdrawn,required TResult Function()  noChange,required TResult Function()  replyUnusable,}) {final _that = this;
switch (_that) {
case TutorOutcome_PlanUpdated():
return planUpdated(_that.added);case TutorOutcome_SuggestionWithdrawn():
return suggestionWithdrawn();case TutorOutcome_NoChange():
return noChange();case TutorOutcome_ReplyUnusable():
return replyUnusable();}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( List<AddedOp> added)?  planUpdated,TResult? Function()?  suggestionWithdrawn,TResult? Function()?  noChange,TResult? Function()?  replyUnusable,}) {final _that = this;
switch (_that) {
case TutorOutcome_PlanUpdated() when planUpdated != null:
return planUpdated(_that.added);case TutorOutcome_SuggestionWithdrawn() when suggestionWithdrawn != null:
return suggestionWithdrawn();case TutorOutcome_NoChange() when noChange != null:
return noChange();case TutorOutcome_ReplyUnusable() when replyUnusable != null:
return replyUnusable();case _:
  return null;

}
}

}

/// @nodoc


class TutorOutcome_PlanUpdated extends TutorOutcome {
  const TutorOutcome_PlanUpdated({required  List<AddedOp> added}): _added = added,super._();
  

 final  List<AddedOp> _added;
 List<AddedOp> get added {
  if (_added is EqualUnmodifiableListView) return _added;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_added);
}


/// Create a copy of TutorOutcome
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$TutorOutcome_PlanUpdatedCopyWith<TutorOutcome_PlanUpdated> get copyWith => _$TutorOutcome_PlanUpdatedCopyWithImpl<TutorOutcome_PlanUpdated>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorOutcome_PlanUpdated&&const DeepCollectionEquality().equals(other.added, _added));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(_added));
}

@override
String toString() {
    return 'TutorOutcome.planUpdated(added: $added)';
}


}

/// @nodoc
abstract mixin class $TutorOutcome_PlanUpdatedCopyWith<$Res> implements $TutorOutcomeCopyWith<$Res> {
  factory $TutorOutcome_PlanUpdatedCopyWith(TutorOutcome_PlanUpdated value, $Res Function(TutorOutcome_PlanUpdated) _then) = _$TutorOutcome_PlanUpdatedCopyWithImpl;
@useResult
$Res call({
 List<AddedOp> added
});




}
/// @nodoc
class _$TutorOutcome_PlanUpdatedCopyWithImpl<$Res>
    implements $TutorOutcome_PlanUpdatedCopyWith<$Res> {
  _$TutorOutcome_PlanUpdatedCopyWithImpl(this._self, this._then);

  final TutorOutcome_PlanUpdated _self;
  final $Res Function(TutorOutcome_PlanUpdated) _then;

/// Create a copy of TutorOutcome
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? added = null,}) {
  return _then(TutorOutcome_PlanUpdated(
added: null == added ? _self._added : added // ignore: cast_nullable_to_non_nullable
as List<AddedOp>,
  ));
}


}

/// @nodoc


class TutorOutcome_SuggestionWithdrawn extends TutorOutcome {
  const TutorOutcome_SuggestionWithdrawn(): super._();
  






@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorOutcome_SuggestionWithdrawn);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'TutorOutcome.suggestionWithdrawn()';
}


}




/// @nodoc


class TutorOutcome_NoChange extends TutorOutcome {
  const TutorOutcome_NoChange(): super._();
  






@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorOutcome_NoChange);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'TutorOutcome.noChange()';
}


}




/// @nodoc


class TutorOutcome_ReplyUnusable extends TutorOutcome {
  const TutorOutcome_ReplyUnusable(): super._();
  






@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is TutorOutcome_ReplyUnusable);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
    return 'TutorOutcome.replyUnusable()';
}


}




// dart format on
