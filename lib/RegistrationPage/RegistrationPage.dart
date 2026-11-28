import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:advocatechaiadmin/Utils/BaseURL.dart' as baseURL;

import '../Utils/AdvocateSpeciality.dart';

class RegistrationPage extends StatefulWidget {
  const RegistrationPage({super.key});

  @override
  State<RegistrationPage> createState() => _RegistrationPageState();
}

class _RegistrationPageState extends State<RegistrationPage> {
  final TextEditingController nameController = TextEditingController();
  final TextEditingController fullNameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController locationTextController = TextEditingController();

  bool _showPassword = false;
  File? pickedImage;
  Uint8List? webImageBytes;
  
  // Location data
  double lattitude = 0.0;
  double longititude = 0.0;

  // Photon Location Search State
  List<Map<String, dynamic>> _locationSuggestions = [];
  bool _isSearchingLocation = false;
  bool _showLocationSuggestions = false;

  List<AdvocateSpeciality> selectedDistricts = [];

  final List<String> bangladeshDistricts = AdvocateSpeciality.values
      .map((e) => e.name)
      .toList();

  // ============ RESPONSIVE HELPERS ============
  bool get _isMobile => MediaQuery.of(context).size.width < 600;
  bool get _isTablet =>
      MediaQuery.of(context).size.width >= 600 &&
      MediaQuery.of(context).size.width < 1024;
  bool get _isDesktop => MediaQuery.of(context).size.width >= 1024;

  double get _formHeight {
    final screenHeight = MediaQuery.of(context).size.height;
    if (_isDesktop) return screenHeight * 0.85;
    if (_isTablet) return screenHeight * 0.80;
    if (screenHeight < 700) return screenHeight * 0.95;
    return screenHeight * 0.90;
  }

  double get _horizontalPadding {
    if (_isDesktop) return 24;
    if (_isTablet) return 20;
    return 14;
  }

  double get _maxContentWidth {
    if (_isDesktop) return 500;
    if (_isTablet) return 600;
    return double.infinity;
  }

  @override
  void dispose() {
    nameController.dispose();
    fullNameController.dispose();
    passwordController.dispose();
    emailController.dispose();
    phoneController.dispose();
    locationTextController.dispose();
    super.dispose();
  }

  // ============ PHOTON LOCATION SEARCH ============
  Future<void> _searchLocations(String query) async {
    if (query.trim().isEmpty) {
      setState(() {
        _locationSuggestions = [];
        _showLocationSuggestions = false;
      });
      return;
    }

    setState(() {
      _isSearchingLocation = true;
      _showLocationSuggestions = true;
    });

    try {
      // Using countrycode=BD to restrict search to Bangladesh
      final uri = Uri.parse(
        'https://photon.komoot.io/api/?q=${Uri.encodeComponent(query)}&limit=50&countrycode=BD',
      );
      final response = await http.get(
        uri,
        headers: {'User-Agent': 'AdvocateChaiAdminApp/1.0'},
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final features = data['features'] as List<dynamic>? ?? [];

        if (!mounted) return;

        setState(() {
          _locationSuggestions = features.map((feature) {
            final properties = feature['properties'] as Map<String, dynamic>?;
            final geometry = feature['geometry'] as Map<String, dynamic>?;
            final coordinates = geometry?['coordinates'] as List<dynamic>?;

            final name = properties?['name'] ?? '';
            final street = properties?['street'] ?? '';
            final city = properties?['city'] ?? '';
            final state = properties?['state'] ?? '';
            final country = properties?['country'] ?? '';

            // Build a clean display label
            final parts = <String>[];
            if (name.isNotEmpty) parts.add(name);
            if (street.isNotEmpty && street != name) parts.add(street);
            if (city.isNotEmpty && city != name) parts.add(city);
            if (state.isNotEmpty && state != city) parts.add(state);
            if (country.isNotEmpty) parts.add(country);

            final displayName = parts.join(', ');

            return {
              'displayName': displayName.isEmpty ? 'Unknown Location' : displayName,
              'lat': coordinates != null && coordinates.length > 1
                  ? (coordinates[1] as num).toDouble()
                  : 0.0,
              'lng': coordinates != null && coordinates.length > 0
                  ? (coordinates[0] as num).toDouble()
                  : 0.0,
            };
          }).toList();
        });
      } else {
        if (mounted) setState(() => _locationSuggestions = []);
      }
    } catch (e) {
      if (kDebugMode) print('Photon search error: $e');
      if (mounted) setState(() => _locationSuggestions = []);
    } finally {
      if (mounted) setState(() => _isSearchingLocation = false);
    }
  }

  void _selectLocation(Map<String, dynamic> place) {
    setState(() {
      locationTextController.text = place['displayName'] as String;
      lattitude = place['lat'] as double;
      longititude = place['lng'] as double;
      _showLocationSuggestions = false;
      _locationSuggestions = [];
    });
    FocusScope.of(context).unfocus();
  }

  // ============ IMAGE PICKER ============
  Future<void> pickImage() async {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library, color: Colors.blue),
              title: const Text('Select from gallery'),
              onTap: () async {
                Navigator.pop(context);
                await _pickImageFromSource(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Colors.blue),
              title: const Text('Take from camera'),
              onTap: () async {
                Navigator.pop(context);
                await _pickImageFromSource(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickImageFromSource(ImageSource source) async {
    XFile? file = await ImagePicker().pickImage(source: source);
    if (file != null) {
      if (kIsWeb) {
        webImageBytes = await file.readAsBytes();
      } else {
        pickedImage = File(file.path);
      }
      if (mounted) setState(() {});
    }
  }

  // ============ SPECIALIST DIALOG ============
  void showDistrictDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, dialogSetState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text(
                "Select Specialist",
                style: TextStyle(color: Colors.blue, fontWeight: FontWeight.bold),
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  children: bangladeshDistricts.map((district) {
                    final isSelected =
                        selectedDistricts.any((s) => s.name == district);
                    return CheckboxListTile(
                      title: Text(district),
                      value: isSelected,
                      onChanged: (value) {
                        dialogSetState(() {
                          if (value == true) {
                            selectedDistricts.add(
                              AdvocateSpecialityExt.fromApi(district),
                            );
                          } else {
                            selectedDistricts
                                .removeWhere((s) => s.name == district);
                          }
                        });
                        setState(() {});
                      },
                    );
                  }).toList(),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("Done", style: TextStyle(color: Colors.blue)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ============ SNACK HELPER ============
  void _showSnack(String message, [Color color = Colors.orange]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(10),
      ),
    );
  }

  // ============ SUBMIT FORM ============
  Future<void> _submitForm() async {
    try {
      final uri = Uri.parse("${baseURL.Urls().baseURL}auth/register");

      if (fullNameController.text.isEmpty) {
        _showSnack("Please enter full name");
        return;
      } else if (nameController.text.isEmpty) {
        _showSnack("Please enter user name");
        return;
      } else if (passwordController.text.isEmpty) {
        _showSnack("Please enter password");
        return;
      } else if (emailController.text.isEmpty) {
        _showSnack("Please enter email");
        return;
      } else if (phoneController.text.isEmpty) {
        _showSnack("Please enter phone");
        return;
      } else if (locationTextController.text.isEmpty) {
        _showSnack("Please select a location from the search list");
        return;
      } else if (selectedDistricts.isEmpty) {
        _showSnack("Please select at least one specialist area");
        return;
      }

      var request = http.MultipartRequest("POST", uri);

      request.fields["name"] = nameController.text.trim();
      request.fields["FullName"] = fullNameController.text.trim();
      request.fields["password"] = passwordController.text.trim();
      request.fields["profileImageId"] = "profileImageId";

      if (kIsWeb && webImageBytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            webImageBytes!,
            filename: '${nameController.text.trim()}.png',
            contentType: http.MediaType('image', 'png'),
          ),
        );
      } else if (!kIsWeb && pickedImage != null) {
        request.files.add(
          await http.MultipartFile.fromPath("file", pickedImage!.path),
        );
      }

      final response = await request.send();
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = jsonDecode(responseBody);

        final String token = decoded["token"];
        final String userId = decoded["userId"];

        if (kDebugMode) {
          print("Admin request created for userId: $userId");
        }

        // -------- Add Contact Info --------
        if (emailController.text.isNotEmpty || phoneController.text.isNotEmpty) {
          final url = Uri.parse(
            "${baseURL.Urls().baseURL}user/contact-info/add?userId=$userId",
          );

          await http.post(
            url,
            headers: {
              "Authorization": "Bearer $token",
              "Content-Type": "application/json",
            },
            body: jsonEncode({
              "userId": userId,
              "email": emailController.text.isNotEmpty
                  ? emailController.text.trim()
                  : null,
              "phone": phoneController.text.isNotEmpty
                  ? phoneController.text.trim()
                  : null,
            }),
          );
        }

        // -------- Add Location --------
        final locationUrl = "${baseURL.Urls().baseURL}userLocation/add";
        await http.post(
          Uri.parse(locationUrl),
          headers: {
            "Authorization": "Bearer $token",
            "Content-Type": "application/json",
          },
          body: jsonEncode({
            "userId": userId,
            "locationName": locationTextController.text.trim(),
            "lattitude": lattitude,
            "longitude": longititude,
          }),
        );

        // -------- Send Admin Join Request --------
        final adminJoinResponse = await http.post(
          Uri.parse("${baseURL.Urls().baseURL}adminJoinRequest/add/$userId"),
          headers: {
            'content-type': 'application/json',
            'Authorization': "Bearer $token",
          },
          body: jsonEncode({
            "userId": userId,
            "advocateSpeciality":
                selectedDistricts.map((e) => e.name).toList(),
          }),
        );

        if (adminJoinResponse.statusCode == 200 ||
            adminJoinResponse.statusCode == 201) {
          setState(() {
            nameController.clear();
            fullNameController.clear();
            passwordController.clear();
            emailController.clear();
            phoneController.clear();
            locationTextController.clear();
            pickedImage = null;
            webImageBytes = null;
            selectedDistricts.clear();
            lattitude = 0.0;
            longititude = 0.0;
          });

          _showSnack(
            "🎉 Admin join request sent successfully! Please wait for approval.",
            Colors.green,
          );
        } else {
          _showSnack("Failed to send admin join request", Colors.red);
        }
      } else {
        if (kDebugMode) print("Register failed: $responseBody");
        _showSnack("Registration failed", Colors.red);
      }
    } catch (e) {
      if (kDebugMode) print("Error: $e");
      _showSnack(e.toString(), Colors.red);
    }
  }

  // ============ UI COMPONENTS ============

  Widget _buildFormHeader() {
    return Container(
      padding: EdgeInsets.all(_isMobile ? 14 : 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.blue, Colors.blueAccent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(30),
          topRight: Radius.circular(30),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(_isMobile ? 8 : 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.admin_panel_settings,
              color: Colors.blue,
              size: _isMobile ? 20 : 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Admin Registration',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: _isMobile ? 16 : 20,
                    fontWeight: FontWeight.bold,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  'Fill in your information',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: _isMobile ? 11 : 12,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(
            color: Colors.blue,
            fontSize: _isMobile ? 13 : 14,
          ),
          hintText: hint,
          hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
          prefixIcon: Icon(icon, color: Colors.blue, size: _isMobile ? 20 : 24),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: EdgeInsets.symmetric(
            horizontal: _isMobile ? 14 : 20,
            vertical: _isMobile ? 14 : 16,
          ),
        ),
      ),
    );
  }

  Widget _buildPasswordField() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: TextField(
        controller: passwordController,
        obscureText: !_showPassword,
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: "Password",
          labelStyle: TextStyle(
            color: Colors.blue,
            fontSize: _isMobile ? 13 : 14,
          ),
          hintText: "At least 6 characters",
          hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
          prefixIcon: Icon(Icons.lock_outline,
              color: Colors.blue, size: _isMobile ? 20 : 24),
          suffixIcon: IconButton(
            icon: Icon(
              _showPassword ? Icons.visibility : Icons.visibility_off,
              color: Colors.blue,
              size: _isMobile ? 20 : 24,
            ),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: EdgeInsets.symmetric(
            horizontal: _isMobile ? 14 : 20,
            vertical: _isMobile ? 14 : 16,
          ),
        ),
      ),
    );
  }

  // Custom Location Field with Photon Search
  Widget _buildLocationField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: BoxDecoration(
            color: Colors.grey[50],
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey[200]!),
          ),
          child: TextField(
            controller: locationTextController,
            style: TextStyle(fontSize: _isMobile ? 14 : 16),
            decoration: InputDecoration(
              labelText: "Location",
              labelStyle: TextStyle(
                color: Colors.blue,
                fontSize: _isMobile ? 13 : 14,
              ),
              hintText: "Search your location...",
              hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
              prefixIcon: Icon(Icons.location_on_outlined,
                  color: Colors.blue, size: _isMobile ? 20 : 24),
              suffixIcon: _isSearchingLocation
                  ? const Padding(
                      padding: EdgeInsets.all(14.0),
                      child: SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.blue,
                        ),
                      ),
                    )
                  : locationTextController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear,
                              color: Colors.grey, size: 20),
                          onPressed: () {
                            locationTextController.clear();
                            setState(() {
                              _locationSuggestions = [];
                              _showLocationSuggestions = false;
                              lattitude = 0.0;
                              longititude = 0.0;
                            });
                          },
                        )
                      : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
              filled: true,
              fillColor: Colors.transparent,
              contentPadding: EdgeInsets.symmetric(
                horizontal: _isMobile ? 14 : 20,
                vertical: _isMobile ? 14 : 16,
              ),
            ),
            onChanged: (value) {
              if (value.trim().length >= 2) {
                _searchLocations(value);
              } else if (value.trim().isEmpty) {
                setState(() {
                  _locationSuggestions = [];
                  _showLocationSuggestions = false;
                });
              }
            },
            onTap: () {
              if (_locationSuggestions.isNotEmpty) {
                setState(() => _showLocationSuggestions = true);
              }
            },
          ),
        ),
        // Suggestions Dropdown
        if (_showLocationSuggestions && _locationSuggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 250),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey[300]!),
              boxShadow: [
                BoxShadow(
                  color: Colors.grey.withOpacity(0.2),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _locationSuggestions.length,
              separatorBuilder: (_, __) =>
                  Divider(height: 1, color: Colors.grey[200]),
              itemBuilder: (context, index) {
                final place = _locationSuggestions[index];
                return InkWell(
                  onTap: () => _selectLocation(place),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        const Icon(Icons.location_on,
                            color: Colors.blue, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            place['displayName'] as String,
                            style: TextStyle(
                              fontSize: _isMobile ? 13 : 14,
                              color: Colors.black87,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildSpecialistSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Specialist Area",
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: Colors.blue,
          ),
        ),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: showDistrictDialog,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: _isMobile ? 14 : 20,
              vertical: _isMobile ? 14 : 16,
            ),
            decoration: BoxDecoration(
              color: Colors.grey[50],
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey[200]!),
            ),
            child: Row(
              children: [
                const Icon(Icons.gavel, color: Colors.blue, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    selectedDistricts.isEmpty
                        ? "Select Specialist"
                        : "${selectedDistricts.length} Specialist(s) selected",
                    style: TextStyle(
                      color: selectedDistricts.isEmpty
                          ? Colors.grey[600]
                          : Colors.black87,
                      fontSize: _isMobile ? 13 : 14,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.arrow_drop_down, color: Colors.blue),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (selectedDistricts.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: selectedDistricts.map((d) {
              return Chip(
                label: Text(d.apiValue),
                onDeleted: () {
                  setState(() {
                    selectedDistricts.remove(d);
                  });
                },
                backgroundColor: Colors.blue.withOpacity(0.1),
                deleteIconColor: Colors.blue,
                labelStyle: const TextStyle(color: Colors.blue),
              );
            }).toList(),
          ),
      ],
    );
  }

  Widget _buildImagePicker() {
    final size = _isMobile ? 100.0 : 120.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Profile Image",
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: Colors.blue,
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: GestureDetector(
            onTap: pickImage,
            child: Container(
              height: size,
              width: size,
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey[300]!),
              ),
              child: pickedImage == null && webImageBytes == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.camera_alt,
                            size: _isMobile ? 32 : 40,
                            color: Colors.grey[400]),
                        const SizedBox(height: 8),
                        Text(
                          "Add Image",
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey[600]),
                        ),
                      ],
                    )
                  : kIsWeb
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.memory(
                            webImageBytes!,
                            width: size,
                            height: size,
                            fit: BoxFit.cover,
                          ),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.file(
                            pickedImage!,
                            width: size,
                            height: size,
                            fit: BoxFit.cover,
                          ),
                        ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSubmitButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: () async {
          FocusScope.of(context).unfocus();

          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (BuildContext context) {
              return AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                content: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.blue),
                    ),
                    SizedBox(height: 16),
                    Text(
                      "Registering...",
                      style: TextStyle(fontSize: 16, color: Colors.blue),
                    ),
                    SizedBox(height: 8),
                    Text(
                      "Please wait",
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              );
            },
          );

          await _submitForm();

          if (mounted) {
            Navigator.pop(context);
          }
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.blue,
          foregroundColor: Colors.white,
          padding: EdgeInsets.symmetric(vertical: _isMobile ? 14 : 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 5,
        ),
        child: Text(
          "Complete Registration",
          style: TextStyle(
            fontSize: _isMobile ? 15 : 16,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Text(
          "Admin Registration",
          style: TextStyle(fontSize: _isMobile ? 16 : 20),
        ),
        backgroundColor: Colors.blue,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: _horizontalPadding,
          vertical: 16,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _maxContentWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header Card
                Container(
                  decoration: const BoxDecoration(
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(30),
                      topRight: Radius.circular(30),
                    ),
                  ),
                  child: _buildFormHeader(),
                ),
                // Form Body
                Container(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.only(
                      bottomLeft: Radius.circular(30),
                      bottomRight: Radius.circular(30),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black12,
                        blurRadius: 10,
                        offset: Offset(0, 5),
                      ),
                    ],
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: _horizontalPadding,
                    vertical: 24,
                  ),
                  child: Column(
                    children: [
                      _buildFormField(
                        controller: fullNameController,
                        label: "Full Name",
                        icon: Icons.badge_outlined,
                        hint: "Enter your full name",
                      ),
                      const SizedBox(height: 14),
                      _buildFormField(
                        controller: nameController,
                        label: "User Name",
                        icon: Icons.person_outline,
                        hint: "Enter a unique username",
                      ),
                      const SizedBox(height: 14),
                      _buildFormField(
                        controller: emailController,
                        label: "Email",
                        icon: Icons.email_outlined,
                        hint: "Enter your email address",
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 14),
                      _buildFormField(
                        controller: phoneController,
                        label: "Mobile Number",
                        icon: Icons.phone_outlined,
                        hint: "01XXXXXXXXX",
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 14),
                      _buildPasswordField(),
                      const SizedBox(height: 14),
                      _buildLocationField(),
                      const SizedBox(height: 18),
                      _buildSpecialistSection(),
                      const SizedBox(height: 18),
                      _buildImagePicker(),
                      const SizedBox(height: 24),
                      _buildSubmitButton(),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}