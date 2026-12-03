/// Where an error happened, for words that fit.
enum Where { connect, folder }

/// What to tell the user for a core error code.
String errorText(String code, {Where where = Where.connect}) => switch (code) {
  'auth' => 'The server did not accept these details',
  'offline' => 'The server cannot be reached',
  'invalid' =>
    where == Where.folder
        ? 'That cannot be a folder name'
        : 'Check the address',
  'unsupported' => 'This server does not tell whose drive this is',
  'proxy' => 'A sign-in page is in the way (an authentication proxy)',
  'exists' =>
    where == Where.folder
        ? 'A file of that name is in the way'
        : 'A server is connected already',
  'not_found' =>
    where == Where.folder
        ? 'That folder is not there any more'
        : 'The sign-in expired; start again',
  _ => 'Something went wrong ($code)',
};
