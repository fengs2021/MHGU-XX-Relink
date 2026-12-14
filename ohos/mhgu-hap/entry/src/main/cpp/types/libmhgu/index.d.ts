export const setHome: (dir: string) => void;
export const setEnv: (name: string, value: string) => void;
export const start: (surfaceId: string, width: number, height: number) => number;
export const stop: () => void;
export const touch: (phase: number, id: number, x: number, y: number) => number;
export const key: (scancode: number, keycode: number, down: number) => number;
export const pullError: () => string;
export const appEvent: (state: number) => number;
