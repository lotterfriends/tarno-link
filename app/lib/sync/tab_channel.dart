/// Nachrichten zwischen den Tabs derselben Web-App. Die eigenen kommen nicht
/// zurück.
abstract interface class TabChannel {
  Stream<String> get messages;
  void send(String message);
  void close();
}
