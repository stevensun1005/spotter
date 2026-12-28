/** A part of the app that loads on use. After a new version is published, a page that is still open cannot load it. */
export function loadPart<T>(part: Promise<T>): Promise<T> {
  return part.catch(() => { throw new Error("网页已更新或网络中断，请刷新网页后再试。"); });
}
