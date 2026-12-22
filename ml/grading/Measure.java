// SPDX-License-Identifier: GPL-3.0-or-later
import de.fabianduerkop.cardindex.ui.grading.Borders;
import de.fabianduerkop.cardindex.ui.grading.Frame;
import java.io.DataInputStream;

/** Replay rectified BGR frames with the compiled Dev detector. One raw measurement per frame. */
class Measure {
    public static void main(String[] args) throws Exception {
        int[] pixels = new int[1260 * 1760];
        byte[] bytes = new byte[pixels.length * 3];
        DataInputStream input = new DataInputStream(System.in);
        while (input.read(bytes, 0, 1) != -1) {
            input.readFully(bytes, 1, bytes.length - 1);
            for (int i = 0, j = 0; i < pixels.length; i++, j += 3) {
                pixels[i] = (bytes[j] & 255) | ((bytes[j + 1] & 255) << 8) | ((bytes[j + 2] & 255) << 16);
            }
            Borders b = new Frame(pixels).borders();
            if (b == null) System.out.println("null");
            else System.out.println("[" + b.getLeft() + "," + b.getRight() + "," + b.getTop() + "," + b.getBottom() + "]");
        }
    }
}
