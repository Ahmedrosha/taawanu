// نقطة الدخول: كل الـFunctions اللي بتترفع على Firebase.
// المنطقة والإعدادات العامة في common.ts.
export {
  createGroup, updateGroupSettings, leaveGroup, removeMember, setRole, setMemberName, moveMember, transferAdmin, deleteGroup, deleteAccount,
} from './groups';
export {
  createInvite, revokeInvite, previewInvite, previewPublicGroup, joinGroup, joinPublicGroup,
} from './invites';
export {
  startKhatma, cycleTick, updateProgress, claimPortion, assignPortion, completePortion, recordProgress, updatePortionProgress,
  closeCyclePortions,
  decideLate,
} from './cycles';
export { addSeat, dropSeat } from './seats';
export { guardNewUser } from './authGuard';
export { claimFcmToken, updateName } from './profile';
export { sendGroupMessage } from './messages';
export { yearRecap } from './recap';
