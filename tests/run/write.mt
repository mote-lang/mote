// Since stage 3
void main() {
    print("before");                        //> before
    List<byte> bytes = [195, 169, 10];
    writeBytes(ref bytes);                  //> é
    writeBytes([]);
    writeBytes(toBytes("x\n"));             //> x
    print("after");                         //> after
}
