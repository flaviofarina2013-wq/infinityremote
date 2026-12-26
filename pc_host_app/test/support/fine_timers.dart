import 'dart:ffi';
import 'dart:io';

/// Come fa l'app in main.cpp e durante una sessione: timer da 1 ms anche senza
/// finestra in vista. Senza, Windows 11 li arrotonda a 15 ms e le misure di
/// velocità dicono altro.
void useFineTimers() {
  if (!Platform.isWindows) return;
  DynamicLibrary.open(
    'winmm.dll',
  ).lookupFunction<Uint32 Function(Uint32), int Function(int)>(
    'timeBeginPeriod',
  )(1);
  final kernel = DynamicLibrary.open('kernel32.dll');
  final heap = kernel.lookupFunction<IntPtr Function(), int Function()>(
    'GetProcessHeap',
  )();
  final state = kernel
      .lookupFunction<
        Pointer<Uint32> Function(IntPtr, Uint32, IntPtr),
        Pointer<Uint32> Function(int, int, int)
      >('HeapAlloc')(heap, 8, 12);
  if (state == nullptr) return;
  // Versione, opzioni toccate (velocità e timer), tutte spente.
  state[0] = 1;
  state[1] = 0x5;
  final self = kernel.lookupFunction<IntPtr Function(), int Function()>(
    'GetCurrentProcess',
  )();
  kernel.lookupFunction<
    Int32 Function(IntPtr, Int32, Pointer<Uint32>, Uint32),
    int Function(int, int, Pointer<Uint32>, int)
  >('SetProcessInformation')(self, 4, state, 12);
  kernel.lookupFunction<
    Int32 Function(IntPtr, Uint32, Pointer<Uint32>),
    int Function(int, int, Pointer<Uint32>)
  >('HeapFree')(heap, 0, state);
}
