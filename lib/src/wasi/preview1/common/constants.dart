/// Shared WASI preview1 constants for minimal host implementations.
const int iovecEntrySize = 8;
const int errnoSuccess = 0;
const int errnoInval = 28;
const int errnoBadf = 8;
const int errnoAgain = 6;
const int errnoExist = 20;
const int errnoIo = 29;
const int errnoIsdir = 31;
const int errnoLoop = 32;
const int errnoMfile = 33;
const int errnoNoent = 44;
const int errnoNosys = 52;
const int errnoNotdir = 54;
const int errnoNotempty = 55;
const int errnoNotsock = 57;
const int errnoNotsup = 58;
const int errnoPerm = 63;
const int errnoNotcapable = 76;
const int errnoPipe = 64;
const int prestatSize = 8;
const int preopenTypeDir = 0;
const int fdstatSize = 24;
const int filestatSize = 64;
const int filestatDeviceOffset = 0;
const int filestatInodeOffset = 8;
const int filestatFiletypeOffset = 16;
const int filestatLinkCountOffset = 24;
const int filestatSizeOffset = 32;
const int filestatAccessTimeOffset = 40;
const int filestatModificationTimeOffset = 48;
const int direntSize = 24;
const int direntNextOffset = 0;
const int direntInodeOffset = 8;
const int direntNameLengthOffset = 16;
const int direntTypeOffset = 20;
const int subscriptionSize = 48;
const int subscriptionTagOffset = 8;
const int subscriptionFdReadwriteFdOffset = 16;
const int eventSize = 32;
const int eventErrorOffset = 8;
const int eventTypeOffset = 10;
const int eventFdReadwriteNbytesOffset = 16;
const int eventFdReadwriteFlagsOffset = 24;
const int eventTypeClock = 0;
const int eventTypeFdRead = 1;
const int eventTypeFdWrite = 2;
const int eventrwflagFdReadwriteHangup = 1;
const int filetypeCharacterDevice = 2;
const int filetypeDirectory = 3;
const int filetypeRegularFile = 4;
const int filetypeSocketDgram = 5;
const int filetypeSocketStream = 6;
const int filetypeSymbolicLink = 7;
const int lookupflagSymlinkFollow = 1;
const int oflagCreat = 1;
const int oflagDirectory = 2;
const int oflagExcl = 4;
const int oflagTrunc = 8;
const int oflagKnownMask = oflagCreat | oflagDirectory | oflagExcl | oflagTrunc;
const int fdflagAppend = 1;
const int fdflagDsync = 2;
const int fdflagNonblock = 4;
const int fdflagRsync = 8;
const int fdflagSync = 16;
const int fdflagKnownMask =
    fdflagAppend | fdflagDsync | fdflagNonblock | fdflagRsync | fdflagSync;
const int socketFdflagKnownMask = fdflagNonblock;
const int riflagRecvPeek = 1;
const int riflagRecvWaitall = 2;
const int riflagKnownMask = riflagRecvPeek | riflagRecvWaitall;
const int roflagRecvDataTruncated = 1;
const int sdflagRd = 1;
const int sdflagWr = 2;
const int sdflagKnownMask = sdflagRd | sdflagWr;
const int rightFdDatasync = 1 << 0;
const int rightFdRead = 1 << 1;
const int rightFdSeek = 1 << 2;
const int rightFdFdstatSetFlags = 1 << 3;
const int rightFdSync = 1 << 4;
const int rightFdTell = 1 << 5;
const int rightFdWrite = 1 << 6;
const int rightFdAdvise = 1 << 7;
const int rightFdAllocate = 1 << 8;
const int rightPathCreateDirectory = 1 << 9;
const int rightPathCreateFile = 1 << 10;
const int rightPathLinkSource = 1 << 11;
const int rightPathLinkTarget = 1 << 12;
const int rightPathOpen = 1 << 13;
const int rightFdReaddir = 1 << 14;
const int rightPathReadlink = 1 << 15;
const int rightPathRenameSource = 1 << 16;
const int rightPathRenameTarget = 1 << 17;
const int rightPathFilestatGet = 1 << 18;
const int rightPathFilestatSetSize = 1 << 19;
const int rightPathFilestatSetTimes = 1 << 20;
const int rightFdFilestatGet = 1 << 21;
const int rightFdFilestatSetSize = 1 << 22;
const int rightFdFilestatSetTimes = 1 << 23;
const int rightPathSymlink = 1 << 24;
const int rightPathRemoveDirectory = 1 << 25;
const int rightPathUnlinkFile = 1 << 26;
const int rightPollFdReadwrite = 1 << 27;
const int rightSockShutdown = 1 << 28;
const int rightSockAccept = 1 << 29;
const int rightsKnownMask = (1 << 30) - 1;
const int rightsAll = rightsKnownMask;
const int rightsDirectoryBase = rightsAll & ~rightFdSeek;
const int rightsReadOnly =
    rightFdRead |
    rightFdSeek |
    rightFdTell |
    rightFdAdvise |
    rightPathOpen |
    rightFdReaddir |
    rightPathReadlink |
    rightPathFilestatGet |
    rightFdFilestatGet |
    rightPollFdReadwrite;
const int rightsSocket =
    rightFdRead |
    rightFdFdstatSetFlags |
    rightFdWrite |
    rightFdFilestatGet |
    rightPollFdReadwrite |
    rightSockShutdown |
    rightSockAccept;
const int rightsSocketInheriting = rightsSocket & ~rightSockAccept;

/// Preview1 imports that should exist and return `ENOSYS` when unsupported.
const List<String> preview1NosysImports = <String>[];

const int clockRealtime = 0;
const int clockMonotonic = 1;
const int clockProcessCpuTimeId = 2;
const int clockThreadCpuTimeId = 3;
