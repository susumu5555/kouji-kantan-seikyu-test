/* Test-version-only storage isolation.
 * Keeps all legacy/unprefixed data untouched and gives this test app its own
 * localStorage keys and IndexedDB databases on the shared GitHub Pages origin.
 */
(() => {
  'use strict';
  const PREFIX = 'kouji-test-v1__';
  if (window.__KOUJI_TEST_STORAGE_ISOLATED__) return;
  Object.defineProperty(window, '__KOUJI_TEST_STORAGE_ISOLATED__', { value: true });

  const nativeStorage = window.localStorage;
  const storageApi = {
    getItem(key) { return nativeStorage.getItem(PREFIX + String(key)); },
    setItem(key, value) { return nativeStorage.setItem(PREFIX + String(key), String(value)); },
    removeItem(key) { return nativeStorage.removeItem(PREFIX + String(key)); },
    clear() {
      const keys = [];
      for (let i = 0; i < nativeStorage.length; i++) {
        const key = nativeStorage.key(i);
        if (key && key.startsWith(PREFIX)) keys.push(key);
      }
      keys.forEach(key => nativeStorage.removeItem(key));
    },
    key(index) {
      const keys = [];
      for (let i = 0; i < nativeStorage.length; i++) {
        const key = nativeStorage.key(i);
        if (key && key.startsWith(PREFIX)) keys.push(key.slice(PREFIX.length));
      }
      return keys[index] ?? null;
    }
  };
  Object.defineProperty(storageApi, 'length', {
    enumerable: true,
    get() {
      let count = 0;
      for (let i = 0; i < nativeStorage.length; i++) {
        const key = nativeStorage.key(i);
        if (key && key.startsWith(PREFIX)) count++;
      }
      return count;
    }
  });
  const storageProxy = new Proxy(storageApi, {
    get(target, prop) {
      if (prop in target) {
        const value = Reflect.get(target, prop);
        return typeof value === 'function' ? value.bind(target) : value;
      }
      return undefined;
    },
    set(_target, prop, value) {
      if (typeof prop === 'string') nativeStorage.setItem(PREFIX + prop, String(value));
      return true;
    },
    deleteProperty(_target, prop) {
      if (typeof prop === 'string') nativeStorage.removeItem(PREFIX + prop);
      return true;
    }
  });
  try {
    Object.defineProperty(window, 'localStorage', { configurable: true, value: storageProxy });
  } catch (error) {
    console.error('Test storage isolation could not wrap localStorage', error);
    throw error;
  }

  const factory = window.indexedDB;
  const proto = window.IDBFactory && window.IDBFactory.prototype;
  if (factory && proto && !proto.__koujiTestPrefixApplied) {
    const originalOpen = proto.open;
    proto.open = function(name, ...args) {
      return originalOpen.call(this, PREFIX + String(name), ...args);
    };
    const originalDelete = proto.deleteDatabase;
    proto.deleteDatabase = function(name) {
      return originalDelete.call(this, PREFIX + String(name));
    };
    Object.defineProperty(proto, '__koujiTestPrefixApplied', { value: true });
  }
  console.info('[test] localStorage / IndexedDB isolated:', PREFIX);
})();
