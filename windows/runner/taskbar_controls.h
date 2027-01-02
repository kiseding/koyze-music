#ifndef RUNNER_TASKBAR_CONTROLS_H_
#define RUNNER_TASKBAR_CONTROLS_H_

#include <windows.h>

// Explorer creates a fresh toolbar whenever it recreates the taskbar button.
class TaskbarControls {
 public:
  explicit TaskbarControls(HWND window);
  static bool ForwardAction(const wchar_t* arguments);
  bool HandleMessage(UINT message);
  const char* Clicked(UINT message, WPARAM wparam) const;
  void Update(bool active, bool playing, bool previous, bool next);

 private:
  void Refresh();
  HWND window_;
  UINT created_;
  bool ready_ = false;
  bool added_ = false;
  bool tasks_installed_ = false;
  bool active_ = false;
  bool playing_ = false;
  bool previous_ = false;
  bool next_ = false;
};

#endif
