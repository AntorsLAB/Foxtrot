import 'dart:js_interop';
@JS('foxtrotMediaInstall')
external void _install(JSFunction callback);
@JS('foxtrotMediaUpdate')
external void _update(String title,String artist,String album,double duration,double position,bool playing,bool previous,bool next);
@JS('foxtrotMediaHasHandler')
external bool _has(String action);
@JS('foxtrotMediaClear')
external void _clear();
bool hasBrowserMediaHandler(String action){try{return _has(action);}catch(_){return false;}}
void installBrowserMedia(void Function(String,double?) handler){
  try{_install(((JSString action,JSNumber? value){handler(action.toDart,value?.toDartDouble);}).toJS);}catch(_){}
}
void updateBrowserMedia(String title,String artist,String album,double duration,double position,bool playing,bool previous,bool next){
  try{_update(title,artist,album,duration,position,playing,previous,next);}catch(_){}
}
void clearBrowserMedia(){try{_clear();}catch(_){}}
